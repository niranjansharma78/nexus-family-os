import os
from datetime import date, timedelta, datetime
import secrets
import calendar
import re
import hashlib
import io
import csv
import json
from fastapi import Depends, FastAPI, HTTPException, Query, UploadFile, File, Response, Header
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import func, inspect, text, or_, and_
from sqlalchemy.orm import Session
from .auth import create_token, current_user, hash_password, verify_password
from .database import Base, engine, get_db, IS_SQLITE
from .models import Budget, Category, Expense, Family, FamilyInvitation, User, Income, RecurringExpense, RecurringPayment, Investment, CreditCardAccount, LoanAccount, FinancialBill, UserProfile, FamilyDependent, FamilyMemberState, FinancialAccount, StatementImportBatch, StatementTransaction, SavingsGoal, GoalContribution, SurplusAllocationPlan, TaxProfile, SurplusGoalAllocation, TaxDeductionRecord, InvestmentTransaction, GoalInvestmentLink, SmsTransactionCandidate, TransactionLearningRule
from .schemas import BudgetUpsert, ExpenseCreate, ExpenseUpdate, InviteRequest, JoinFamilyRequest, LoginRequest, RegisterRequest, IncomeCreate, RecurringExpenseCreate, RecurringPaymentCreate, InvestmentCreate, AutoBudgetConfirm, CreditCardCreate, LoanCreate, BillCreate, ProfileUpdate, FamilyDependentCreate, FamilyMemberLinkRequest, FamilyMemberInviteRequest, FinancialAccountCreate, StatementExpenseConfirm, StatementIncomeConfirm, SavingsGoalCreate, GoalContributionCreate, SurplusAllocationConfirm, TaxProfileUpsert, SurplusGoalAllocationInput, TaxDeductionCreate, InvestmentExecutionCreate, InvestmentValueUpdate, GoalInvestmentLinkCreate, SimpleGoalAllocationRequest, SimpleInvestmentAllocationRequest, CurrencyUpdate, StatementLoanConfirm, SmsCandidateImportRequest, SmsCandidateClassify, TransactionRuleUpsert, CloudInviteAcceptRequest
from .transaction_intelligence import classify_basic, apply_rules, opposite_pair_query, normalize_text



def _norm_header(value):
    s=str(value or "").strip().lower()
    # remove currency/format noise commonly appended by Indian banks
    s=re.sub(r"\((inr|rs\.?|₹)\)","",s,flags=re.I)
    s=s.replace("₹"," ").replace("rs."," ").replace("inr"," ")
    s=re.sub(r"[^a-z0-9]+","",s)
    return s

def _parse_money(value):
    if value is None or value=="":
        return 0.0
    if isinstance(value,(int,float)):
        return float(value)
    s=str(value).strip()
    s=s.replace(",","").replace("₹","").replace("INR","").replace("inr","").replace("Rs.","").replace("rs.","")
    s=s.replace("(","-").replace(")","")
    s=s.strip()
    try:
        return float(s)
    except Exception:
        return 0.0

def _parse_statement_date(value):
    if isinstance(value,datetime):
        return value.date()
    if isinstance(value,date):
        return value
    s=str(value or "").strip()
    for fmt in (
        "%d/%m/%Y","%d-%m-%Y","%Y-%m-%d","%d/%m/%y","%d-%m-%y",
        "%d %b %Y","%d-%b-%Y","%d %B %Y","%m/%d/%Y",
        "%d.%m.%Y","%d.%m.%y"
    ):
        try:
            return datetime.strptime(s,fmt).date()
        except Exception:
            pass
    try:
        return datetime.fromisoformat(s).date()
    except Exception:
        return None

_HEADER_ALIASES={
    "date":[
        "transactiondate","txndate","date","valuedate","postingdate","transactiondt",
        "trandate","transdate","bookdate"
    ],
    "description":[
        "transactionremarks","narration","description","particulars","transactiondetails",
        "remarks","details","transactiondescription","narrative","memo"
    ],
    "reference":[
        "chequenumber","chequeno","chqno","reference","referenceno","refno",
        "transactionid","transactionref","utr","utrno"
    ],
    "debit":[
        "withdrawalamount","withdrawal","debit","debitamount","dramount","withdrawals",
        "amountwithdrawn","debits","debitamt","dr"
    ],
    "credit":[
        "depositamount","deposit","credit","creditamount","cramount","deposits",
        "amountdeposited","credits","creditamt","cr"
    ],
    "amount":[
        "amount","transactionamount","txnamount","transactionamt","amt"
    ],
    "type":[
        "type","drcr","debitcredit","crdr","transactiontype","txn type"
    ],
    "balance":[
        "balance","closingbalance","runningbalance","availablebalance","ledgerbalance"
    ],
}

def _match_header(headers,kind):
    candidates=_HEADER_ALIASES[kind]
    normalized=[(_norm_header(h),h) for h in headers if str(h or "").strip()]
    # exact first
    for n,h in normalized:
        if n in candidates:
            return h
    # then containment; useful for headings such as Withdrawal Amount (INR)
    scored=[]
    for n,h in normalized:
        for c in candidates:
            if c and (c in n or n in c):
                score=min(len(c),len(n))
                scored.append((score,h))
    if scored:
        scored.sort(reverse=True,key=lambda x:x[0])
        return scored[0][1]
    return None

def _looks_like_statement_header(row):
    vals=[str(x or "").strip() for x in row]
    norms=[_norm_header(x) for x in vals if str(x or "").strip()]
    joined=" ".join(norms)
    has_date=any(any(alias==n or alias in n for alias in _HEADER_ALIASES["date"]) for n in norms)
    has_money=any(
        any(alias==n or alias in n for alias in (
            _HEADER_ALIASES["debit"]+_HEADER_ALIASES["credit"]+_HEADER_ALIASES["amount"]+_HEADER_ALIASES["balance"]
        )) for n in norms
    )
    return has_date and has_money and len(norms)>=3

def _read_xlsx(content):
    from openpyxl import load_workbook
    wb=load_workbook(io.BytesIO(content),read_only=True,data_only=True)
    ws=wb.active
    return [list(r) for r in ws.iter_rows(values_only=True)]

def _read_xls(content):
    try:
        import xlrd
    except Exception:
        raise HTTPException(500,"XLS support is not installed. Restart backend after requirements update.")
    wb=xlrd.open_workbook(file_contents=content)
    ws=wb.sheet_by_index(0)
    rows=[]
    for i in range(ws.nrows):
        vals=[]
        for j in range(ws.ncols):
            cell=ws.cell(i,j)
            value=cell.value
            if cell.ctype==xlrd.XL_CELL_DATE:
                try:
                    value=xlrd.xldate_as_datetime(value,wb.datemode)
                except Exception:
                    pass
            vals.append(value)
        rows.append(vals)
    return rows

def _read_pdf_rows(content):
    """
    Best-effort text-PDF parser.
    It deliberately does not OCR image-only PDFs. If text/table extraction is not
    possible, Nexus asks for another bank export instead of silently guessing.
    """
    try:
        from pypdf import PdfReader
    except Exception:
        raise HTTPException(500,"PDF support is not installed. Restart backend after requirements update.")
    reader=PdfReader(io.BytesIO(content))
    lines=[]
    for page in reader.pages:
        text=page.extract_text() or ""
        lines.extend([x.strip() for x in text.splitlines() if x.strip()])
    if not lines:
        raise HTTPException(400,"This PDF appears to be image/scanned or password protected. Please use XLS/XLSX/CSV, or an unlocked text PDF.")
    # Convert lines into loose columns using runs of 2+ spaces/tabs.
    rows=[]
    for line in lines:
        parts=[x.strip() for x in re.split(r"\t+|\s{2,}",line) if x.strip()]
        if parts:
            rows.append(parts)
    return rows

def _statement_rows(filename,content):
    name=(filename or "").lower()
    if name.endswith(".xlsx"):
        rows=_read_xlsx(content)
    elif name.endswith(".xls"):
        rows=_read_xls(content)
    elif name.endswith(".pdf"):
        rows=_read_pdf_rows(content)
    else:
        text_data=content.decode("utf-8-sig",errors="replace")
        sample=text_data[:4096]
        try:
            dialect=csv.Sniffer().sniff(sample,delimiters=",;\t|")
        except Exception:
            dialect=csv.excel
        rows=list(csv.reader(io.StringIO(text_data),dialect))

    if not rows:
        return [],[]

    header_idx=None
    # banks frequently have title/account metadata for 5-15 rows before data headers
    for idx,row in enumerate(rows[:40]):
        if _looks_like_statement_header(row):
            header_idx=idx
            break

    # PDF fallback: sometimes the bank output becomes one line per header.
    if header_idx is None and name.endswith(".pdf"):
        # We cannot reliably reconstruct a table if extraction did not preserve columns.
        # Return detected pseudo headers for a helpful error rather than guessing amounts.
        detected=[]
        for row in rows[:40]:
            detected.extend([str(x).strip() for x in row if str(x).strip()])
        raise HTTPException(
            400,
            "Nexus could read the PDF text but could not reconstruct its transaction table automatically. "
            "Please upload the bank's XLS/XLSX/CSV export for this statement."
        )

    if header_idx is None:
        # choose the first sufficiently populated row as a last-resort candidate
        for idx,row in enumerate(rows[:40]):
            if sum(bool(str(x or "").strip()) for x in row)>=4:
                header_idx=idx
                break
    if header_idx is None:
        raise HTTPException(400,"Could not locate the transaction table header.")

    raw_headers=[str(x or "").strip() for x in rows[header_idx]]
    # drop completely empty columns while preserving indexes
    keep=[i for i,h in enumerate(raw_headers) if h]
    headers=[raw_headers[i] for i in keep]

    data=[]
    for row in rows[header_idx+1:]:
        vals=[row[i] if i<len(row) else None for i in keep]
        if any(v not in (None,"") and str(v).strip() for v in vals):
            data.append(dict(zip(headers,vals)))
    return headers,data

def _normalize_statement_records(headers,rows):
    clean_headers=[h for h in headers if str(h or "").strip()]
    if not clean_headers:
        raise HTTPException(400,"No statement header row found")

    date_col=_match_header(clean_headers,"date")
    desc_col=_match_header(clean_headers,"description")
    ref_col=_match_header(clean_headers,"reference")
    debit_col=_match_header(clean_headers,"debit")
    credit_col=_match_header(clean_headers,"credit")
    amount_col=_match_header(clean_headers,"amount")
    type_col=_match_header(clean_headers,"type")
    balance_col=_match_header(clean_headers,"balance")

    if not date_col:
        raise HTTPException(
            400,
            f"Nexus could not identify the transaction-date column. Detected columns: {clean_headers}"
        )
    if not desc_col:
        desc_col=ref_col

    if not (debit_col or credit_col or amount_col):
        raise HTTPException(
            400,
            "Nexus could not identify the debit/credit amount columns automatically. "
            f"Detected columns: {clean_headers}"
        )

    out=[]
    for row in rows:
        d=_parse_statement_date(row.get(date_col))
        if not d:
            continue

        debit=_parse_money(row.get(debit_col)) if debit_col else 0.0
        credit=_parse_money(row.get(credit_col)) if credit_col else 0.0

        if amount_col and not debit and not credit:
            amt=_parse_money(row.get(amount_col))
            typ=str(row.get(type_col) or "").strip().lower() if type_col else ""
            if any(x in typ for x in ("cr","credit","deposit")):
                credit=abs(amt)
            elif any(x in typ for x in ("dr","debit","withdraw")):
                debit=abs(amt)
            elif amt<0:
                debit=abs(amt)
            else:
                debit=abs(amt)

        debit=abs(float(debit or 0))
        credit=abs(float(credit or 0))
        if debit==0 and credit==0:
            continue

        out.append({
            "txn_date":d,
            "description":str(row.get(desc_col) or "").strip() if desc_col else "",
            "reference":str(row.get(ref_col) or "").strip() if ref_col else "",
            "debit":debit,
            "credit":credit,
            "balance":_parse_money(row.get(balance_col))
                if balance_col and row.get(balance_col) not in (None,"") else None,
        })

    if not out:
        raise HTTPException(
            400,
            "Nexus recognized the statement columns but could not read any transaction rows. "
            "Please check whether the statement is password protected or uses an unusual layout."
        )
    return out

# v2.8: local SQLite keeps the historical lightweight migration path.
# PostgreSQL/Supabase schema creation is deliberate via `python -m app.cloud_schema`.
if IS_SQLITE:
    Base.metadata.create_all(bind=engine)

    # Lightweight migrations for existing SQLite databases.
    with engine.begin() as conn:
        inspector = inspect(engine)
        family_cols = [c["name"] for c in inspector.get_columns("families")]
        if "currency_code" not in family_cols:
            conn.execute(text("ALTER TABLE families ADD COLUMN currency_code VARCHAR(10) DEFAULT 'INR'"))
        user_cols = [c["name"] for c in inspector.get_columns("users")]
        if "role" not in user_cols:
            conn.execute(text("ALTER TABLE users ADD COLUMN role VARCHAR(30) DEFAULT 'admin'"))
            conn.execute(text("UPDATE users SET role = CASE WHEN is_admin = 1 THEN 'admin' ELSE 'adult' END WHERE role IS NULL"))
        if "subscription_plan" not in user_cols:
            conn.execute(text("ALTER TABLE users ADD COLUMN subscription_plan VARCHAR(20) DEFAULT 'free'"))
            # Existing local/pilot users were previously using the Plan Simulator to test
            # premium features. Preserve that access during migration; newly registered
            # users still default to FREE.
            conn.execute(text("UPDATE users SET subscription_plan='ai'"))
        expense_cols = [c["name"] for c in inspector.get_columns("expenses")]
        if "source" not in expense_cols:
            conn.execute(text("ALTER TABLE expenses ADD COLUMN source VARCHAR(30) DEFAULT 'manual'"))
        if "budgets" in inspector.get_table_names():
            budget_cols = [c["name"] for c in inspector.get_columns("budgets")]
            if "scope_key" not in budget_cols:
                conn.execute(text("ALTER TABLE budgets ADD COLUMN scope_key VARCHAR(80)"))
        if "family_dependents" in inspector.get_table_names():
            dep_cols = [c["name"] for c in inspector.get_columns("family_dependents")]
            if "linked_user_id" not in dep_cols:
                conn.execute(text("ALTER TABLE family_dependents ADD COLUMN linked_user_id INTEGER"))
        if "family_invitations" in inspector.get_table_names():
            inv_cols = [c["name"] for c in inspector.get_columns("family_invitations")]
            if "family_member_id" not in inv_cols:
                conn.execute(text("ALTER TABLE family_invitations ADD COLUMN family_member_id INTEGER"))
        if "tax_profiles" in inspector.get_table_names():
            tax_cols = [c["name"] for c in inspector.get_columns("tax_profiles")]
            if "tax_reserve_mode" not in tax_cols:
                conn.execute(text("ALTER TABLE tax_profiles ADD COLUMN tax_reserve_mode VARCHAR(20) DEFAULT 'amount'"))
            if "tax_reserve_percent" not in tax_cols:
                conn.execute(text("ALTER TABLE tax_profiles ADD COLUMN tax_reserve_percent FLOAT DEFAULT 0"))
            if "taxpayer_type" not in tax_cols:
                conn.execute(text("ALTER TABLE tax_profiles ADD COLUMN taxpayer_type VARCHAR(30) DEFAULT 'salary'"))
        if "investments" in inspector.get_table_names():
            inv_cols = [c["name"] for c in inspector.get_columns("investments")]
            if "institution" not in inv_cols:
                conn.execute(text("ALTER TABLE investments ADD COLUMN institution VARCHAR(120) DEFAULT ''"))
            if "risk_level" not in inv_cols:
                conn.execute(text("ALTER TABLE investments ADD COLUMN risk_level VARCHAR(20) DEFAULT 'medium'"))
            if "investment_date" not in inv_cols:
                conn.execute(text("ALTER TABLE investments ADD COLUMN investment_date DATE"))
            if "maturity_date" not in inv_cols:
                conn.execute(text("ALTER TABLE investments ADD COLUMN maturity_date DATE"))
            if "units" not in inv_cols:
                conn.execute(text("ALTER TABLE investments ADD COLUMN units FLOAT DEFAULT 0"))
            if "status" not in inv_cols:
                conn.execute(text("ALTER TABLE investments ADD COLUMN status VARCHAR(20) DEFAULT 'active'"))
            if "source" not in inv_cols:
                conn.execute(text("ALTER TABLE investments ADD COLUMN source VARCHAR(30) DEFAULT 'manual'"))
        if "credit_cards" in inspector.get_table_names():
            card_cols = [c["name"] for c in inspector.get_columns("credit_cards")]
            if "statement_due" not in card_cols:
                conn.execute(text("ALTER TABLE credit_cards ADD COLUMN statement_due FLOAT DEFAULT 0"))
            if "payment_plan" not in card_cols:
                conn.execute(text("ALTER TABLE credit_cards ADD COLUMN payment_plan VARCHAR(30) DEFAULT 'full'"))
            if "custom_planned_payment" not in card_cols:
                conn.execute(text("ALTER TABLE credit_cards ADD COLUMN custom_planned_payment FLOAT DEFAULT 0"))
app = FastAPI(title="Nexus Family OS API", version="2.8.0")
app.add_middleware(
    CORSMiddleware, allow_origins=["*"], allow_credentials=True,
    allow_methods=["*"], allow_headers=["*"],
)

DEFAULT_CATEGORIES = ["Groceries", "Home & Utilities", "Transport", "Education", "Medical", "Dining", "Shopping", "Entertainment", "EMI & Loans", "Other"]
VALID_ROLES = {"admin", "adult", "dependent", "viewer"}
VALID_VISIBILITY = {"family", "admin", "private"}
VALID_BUDGET_SCOPE = {"family", "category", "member", "payment_mode"}

def _planned_card_payment(r: CreditCardAccount) -> float:
    statement=float(r.statement_due or 0)
    minimum=float(r.minimum_due or 0)
    custom=float(r.custom_planned_payment or 0)
    plan=(r.payment_plan or "full").lower()
    if plan=="minimum":
        return min(minimum, statement) if statement>0 else minimum
    if plan=="custom":
        return min(custom, statement) if statement>0 else custom
    return statement

def visible_expense_filter(user: User):
    if user.is_admin:
        return or_(Expense.visibility == "family", Expense.visibility == "admin", Expense.user_id == user.id)
    return or_(Expense.visibility == "family", Expense.user_id == user.id)

def serialize_expense(r: Expense):
    return {"id": r.id, "amount": r.amount, "expense_date": r.expense_date, "payment_mode": r.payment_mode,
            "note": r.note, "visibility": r.visibility, "source": r.source, "category": r.category.name,
            "category_id": r.category_id, "member": r.user.name, "member_id": r.user_id}

def _require_nexus_admin(x_nexus_admin_key:str|None):
    expected=os.getenv("NEXUS_ADMIN_KEY","").strip()
    if not expected:
        raise HTTPException(503,"Nexus Admin Console is disabled until NEXUS_ADMIN_KEY is configured")
    if not x_nexus_admin_key or not secrets.compare_digest(x_nexus_admin_key,expected):
        raise HTTPException(403,"Invalid Nexus admin key")

def _require_sms_plus(user:User):
    plan=(user.subscription_plan or "free").lower()
    if plan not in {"plus","ai"}:
        raise HTTPException(403,"SMS transaction automation requires Nexus Plus or AI")

def _sms_guess(direction:str, merchant:str):
    return classify_basic(direction,merchant)

@app.post("/sms-transactions/import")
def sms_import(
    payload:SmsCandidateImportRequest,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    _require_sms_plus(user)
    imported=0;duplicates=0
    for item in payload.items[:1000]:
        if item.amount<=0 or item.direction not in {"debit","credit"}:
            continue
        key_src=f"{user.family_id}|{item.sms_date.isoformat()}|{item.sender}|{item.direction}|{item.amount:.2f}|{item.reference_hint}|{item.account_hint}"
        dedupe=hashlib.sha256(key_src.encode("utf-8")).hexdigest()
        if db.query(SmsTransactionCandidate).filter(
            SmsTransactionCandidate.dedupe_key==dedupe
        ).first():
            duplicates+=1
            continue
        rules=db.query(TransactionLearningRule).filter(
            TransactionLearningRule.family_id==user.family_id,
            TransactionLearningRule.user_id==user.id,
            TransactionLearningRule.is_active==True
        ).all()
        classification,confidence,matched_rule=apply_rules(
            item.direction,item.merchant_hint,item.account_hint,rules)
        linked_expense_id=None
        linked_income_id=None
        status="needs_review"

        if matched_rule is not None and confidence>=0.99:
            if classification=="ignore":
                status="ignored"
            elif classification=="transfer":
                status="matched"
            else:
                status="suggested"

        twin=opposite_pair_query(
            db,SmsTransactionCandidate,user.family_id,user.id,item)
        same_ref=bool(twin and item.reference_hint and twin.reference_hint
            and item.reference_hint.lower()==twin.reference_hint.lower())
        same_account_pair=bool(twin and item.account_hint and twin.account_hint
            and item.account_hint!=twin.account_hint)
        if twin and (same_ref or same_account_pair):
            classification="transfer"
            confidence=0.99
            status="matched"
            twin.classification="transfer"
            twin.confidence=max(float(twin.confidence or 0),0.99)
            if twin.status=="needs_review":
                twin.status="matched"
        # First match transactions already entered manually/imported. Amount + nearby date
        # is intentionally conservative; user confirms the candidate before it is closed.
        d=item.sms_date.date()
        if item.direction=="debit":
            existing=db.query(Expense).filter(
                Expense.family_id==user.family_id,
                Expense.user_id==user.id,
                Expense.amount==float(item.amount),
                Expense.expense_date>=d-timedelta(days=1),
                Expense.expense_date<=d+timedelta(days=1)
            ).order_by(Expense.expense_date.desc()).first()
            if existing:
                linked_expense_id=existing.id
                classification="expense"
                confidence=max(confidence,0.97)
                status="matched"
        else:
            existing=db.query(Income).filter(
                Income.family_id==user.family_id,
                Income.user_id==user.id,
                Income.amount==float(item.amount),
                Income.income_date>=d-timedelta(days=1),
                Income.income_date<=d+timedelta(days=1)
            ).order_by(Income.income_date.desc()).first()
            if existing:
                linked_income_id=existing.id
                classification="income"
                confidence=max(confidence,0.97)
                status="matched"
        # High-confidence learned merchant rules can auto-map after repeated confirmation.
        # Account Business/Own-transfer rules never create personal income/expense.
        if (
            matched_rule is not None
            and getattr(matched_rule,"rule_type","")=="merchant"
            and (matched_rule.confirmations or 0)>=3
            and linked_expense_id is None and linked_income_id is None
            and status not in {"ignored","matched"}
        ):
            if classification=="expense" and matched_rule.category_id:
                category=db.query(Category).filter(
                    Category.id==matched_rule.category_id,
                    Category.family_id==user.family_id
                ).first()
                if category:
                    expense=Expense(
                        family_id=user.family_id,user_id=user.id,
                        category_id=category.id,amount=float(item.amount),
                        expense_date=d,payment_mode="Bank Debit",
                        note=item.merchant_hint[:500],visibility="family",source="sms"
                    )
                    db.add(expense);db.flush()
                    linked_expense_id=expense.id
                    status="auto_mapped"
                    confidence=max(confidence,0.995)
            elif classification=="income":
                inc=Income(
                    family_id=user.family_id,user_id=user.id,amount=float(item.amount),
                    income_date=d,source_name=(item.merchant_hint or item.sender or "Bank credit")[:120],
                    income_type="Other Income",payment_mode="Bank Transfer",
                    note="Auto-mapped from learned SMS rule",visibility="family"
                )
                db.add(inc);db.flush()
                linked_income_id=inc.id
                status="auto_mapped"
                confidence=max(confidence,0.995)

        row=SmsTransactionCandidate(
            family_id=user.family_id,user_id=user.id,sms_date=item.sms_date,
            sender=item.sender[:80],direction=item.direction,amount=float(item.amount),
            merchant_hint=item.merchant_hint[:160],account_hint=item.account_hint[:40],
            reference_hint=item.reference_hint[:100],classification=classification,
            confidence=confidence,status=status,dedupe_key=dedupe,
            linked_expense_id=linked_expense_id,linked_income_id=linked_income_id
        )
        db.add(row); imported+=1
    db.commit()
    return {"imported":imported,"duplicates":duplicates}

@app.get("/sms-transactions")
def sms_list(
    status:str="needs_review",
    limit:int=Query(default=200,ge=1,le=1000),
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    _require_sms_plus(user)
    q=db.query(SmsTransactionCandidate).filter(
        SmsTransactionCandidate.family_id==user.family_id,
        SmsTransactionCandidate.user_id==user.id
    )
    if status!="all":
        q=q.filter(SmsTransactionCandidate.status==status)
    rows=q.order_by(SmsTransactionCandidate.sms_date.desc()).limit(limit).all()
    return [{
        "id":x.id,"sms_date":x.sms_date,"sender":x.sender,"direction":x.direction,
        "amount":x.amount,"merchant_hint":x.merchant_hint,"account_hint":x.account_hint,
        "reference_hint":x.reference_hint,"classification":x.classification,
        "confidence":x.confidence,"status":x.status,
        "linked_expense_id":x.linked_expense_id,"linked_income_id":x.linked_income_id
    } for x in rows]

@app.post("/sms-transactions/{candidate_id}/classify")
def sms_classify(
    candidate_id:int,
    payload:SmsCandidateClassify,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    _require_sms_plus(user)
    row=db.query(SmsTransactionCandidate).filter(
        SmsTransactionCandidate.id==candidate_id,
        SmsTransactionCandidate.family_id==user.family_id,
        SmsTransactionCandidate.user_id==user.id
    ).first()
    if not row: raise HTTPException(404,"SMS transaction not found")
    cls=payload.classification
    allowed={"expense","income","transfer","loan","loan_payment","refund","investment","ignore"}
    if cls not in allowed: raise HTTPException(400,"Unsupported classification")
    row.classification=cls

    if payload.create_record and cls=="expense" and row.linked_expense_id is None:
        category=None
        if payload.category_id:
            category=db.query(Category).filter(
                Category.id==payload.category_id,
                Category.family_id==user.family_id
            ).first()
        if not category:
            category=db.query(Category).filter(
                Category.family_id==user.family_id,
                func.lower(Category.name)=="other"
            ).first()
        if not category:
            category=db.query(Category).filter(Category.family_id==user.family_id).first()
        if not category: raise HTTPException(400,"Add at least one expense category first")
        existing=db.query(Expense).filter(
            Expense.family_id==user.family_id,
            Expense.user_id==user.id,
            Expense.expense_date==row.sms_date.date(),
            Expense.amount==row.amount,
            Expense.source=="sms"
        ).first()
        if existing:
            row.linked_expense_id=existing.id
        else:
            expense=Expense(
                family_id=user.family_id,user_id=user.id,category_id=category.id,
                amount=row.amount,expense_date=row.sms_date.date(),
                payment_mode="Bank Debit",note=row.merchant_hint,
                visibility="family",source="sms"
            )
            db.add(expense);db.flush();row.linked_expense_id=expense.id

    elif payload.create_record and cls=="income" and row.linked_income_id is None:
        existing=db.query(Income).filter(
            Income.family_id==user.family_id,
            Income.user_id==user.id,
            Income.income_date==row.sms_date.date(),
            Income.amount==row.amount
        ).first()
        if existing:
            row.linked_income_id=existing.id
        else:
            inc=Income(
                family_id=user.family_id,user_id=user.id,amount=row.amount,
                income_date=row.sms_date.date(),
                source_name=(row.merchant_hint or row.sender or "Bank credit")[:120],
                income_type="Other Income",payment_mode="Bank Transfer",
                note="Captured from financial SMS",visibility="family"
            )
            db.add(inc);db.flush();row.linked_income_id=inc.id

    # Learn from explicit user confirmation. Account-last-4 rules are stronger than
    # merchant rules because they let Nexus keep business banking out of personal budgets.
    merchant_pattern=normalize_text(row.merchant_hint)
    if row.account_hint:
        account_rule=db.query(TransactionLearningRule).filter(
            TransactionLearningRule.family_id==user.family_id,
            TransactionLearningRule.user_id==user.id,
            TransactionLearningRule.rule_type=="account",
            TransactionLearningRule.pattern==row.account_hint
        ).first()
        if not account_rule:
            account_rule=TransactionLearningRule(
                family_id=user.family_id,user_id=user.id,rule_type="account",
                pattern=row.account_hint,account_scope="personal",
                classification="",category_id=None,
                confirmations=1,is_active=True)
            db.add(account_rule)
        else:
            # A normal personal account can contain both debits and credits; do not
            # learn "all transactions from this account are expenses/income".
            if account_rule.account_scope=="personal":
                account_rule.classification=""
                account_rule.category_id=None
            account_rule.confirmations=(account_rule.confirmations or 0)+1

    if merchant_pattern and merchant_pattern not in {"bank transaction",""}:
        merchant_rule=db.query(TransactionLearningRule).filter(
            TransactionLearningRule.family_id==user.family_id,
            TransactionLearningRule.user_id==user.id,
            TransactionLearningRule.rule_type=="merchant",
            TransactionLearningRule.pattern==merchant_pattern
        ).first()
        if not merchant_rule:
            merchant_rule=TransactionLearningRule(
                family_id=user.family_id,user_id=user.id,rule_type="merchant",
                pattern=merchant_pattern,classification=cls,
                category_id=payload.category_id,confirmations=1,is_active=True)
            db.add(merchant_rule)
        else:
            merchant_rule.classification=cls
            if payload.category_id: merchant_rule.category_id=payload.category_id
            merchant_rule.confirmations=(merchant_rule.confirmations or 0)+1

    row.status="ignored" if cls=="ignore" else "classified"
    db.commit()
    return {
        "id":row.id,"classification":row.classification,"status":row.status,
        "linked_expense_id":row.linked_expense_id,
        "linked_income_id":row.linked_income_id
    }

@app.get("/transaction-intelligence/accounts")
def ti_accounts(
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    _require_sms_plus(user)
    hints=[x[0] for x in db.query(SmsTransactionCandidate.account_hint).filter(
        SmsTransactionCandidate.family_id==user.family_id,
        SmsTransactionCandidate.user_id==user.id,
        SmsTransactionCandidate.account_hint!=""
    ).distinct().all()]
    rules=db.query(TransactionLearningRule).filter(
        TransactionLearningRule.family_id==user.family_id,
        TransactionLearningRule.user_id==user.id,
        TransactionLearningRule.rule_type=="account",
        TransactionLearningRule.is_active==True
    ).all()
    by={r.pattern:r for r in rules}
    return [{
        "last4":h,
        "scope":by[h].account_scope if h in by else "personal",
        "classification":by[h].classification if h in by else "",
        "confirmations":by[h].confirmations if h in by else 0
    } for h in sorted(hints)]

@app.post("/transaction-intelligence/rules")
def ti_rule_upsert(
    payload:TransactionRuleUpsert,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    _require_sms_plus(user)
    if payload.rule_type not in {"account","merchant"}:
        raise HTTPException(400,"Unsupported rule type")
    if payload.account_scope not in {"personal","business","own_transfer"}:
        raise HTTPException(400,"Unsupported account scope")
    pattern=payload.pattern.strip().lower() if payload.rule_type=="merchant" else payload.pattern.strip()
    if not pattern: raise HTTPException(400,"Pattern is required")
    row=db.query(TransactionLearningRule).filter(
        TransactionLearningRule.family_id==user.family_id,
        TransactionLearningRule.user_id==user.id,
        TransactionLearningRule.rule_type==payload.rule_type,
        TransactionLearningRule.pattern==pattern
    ).first()
    if not row:
        row=TransactionLearningRule(
            family_id=user.family_id,user_id=user.id,rule_type=payload.rule_type,
            pattern=pattern,account_scope=payload.account_scope,
            classification=payload.classification,category_id=payload.category_id,
            confirmations=1,is_active=True)
        db.add(row)
    else:
        row.account_scope=payload.account_scope
        row.classification=payload.classification
        row.category_id=payload.category_id
        row.confirmations=(row.confirmations or 0)+1
        row.is_active=True
    db.commit()
    return {"ok":True,"id":row.id}

@app.get("/transaction-intelligence/rules")
def ti_rules(
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    _require_sms_plus(user)
    rows=db.query(TransactionLearningRule).filter(
        TransactionLearningRule.family_id==user.family_id,
        TransactionLearningRule.user_id==user.id,
        TransactionLearningRule.is_active==True
    ).order_by(TransactionLearningRule.updated_at.desc()).all()
    return [{
        "id":r.id,"rule_type":r.rule_type,"pattern":r.pattern,
        "account_scope":r.account_scope,"classification":r.classification,
        "category_id":r.category_id,"confirmations":r.confirmations
    } for r in rows]

@app.post("/transaction-intelligence/reanalyse")
def ti_reanalyse(
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    _require_sms_plus(user)
    rules=db.query(TransactionLearningRule).filter(
        TransactionLearningRule.family_id==user.family_id,
        TransactionLearningRule.user_id==user.id,
        TransactionLearningRule.is_active==True
    ).all()
    rows=db.query(SmsTransactionCandidate).filter(
        SmsTransactionCandidate.family_id==user.family_id,
        SmsTransactionCandidate.user_id==user.id
    ).all()
    changed=0
    for row in rows:
        if row.status in {"classified","ignored"}:
            continue
        cls,conf,rule=apply_rules(
            row.direction,row.merchant_hint,row.account_hint,rules)
        if cls!=row.classification or conf>float(row.confidence or 0):
            row.classification=cls
            row.confidence=conf
            if rule is not None and conf>=0.99:
                row.status="ignored" if cls=="ignore" else ("matched" if cls=="transfer" else "suggested")
            changed+=1
    db.commit()
    return {"reanalyzed":len(rows),"changed":changed}

@app.get("/nexus-admin/overview")
def nexus_admin_overview(
    x_nexus_admin_key:str|None=Header(default=None),
    db:Session=Depends(get_db)
):
    _require_nexus_admin(x_nexus_admin_key)
    users=db.query(User).count()
    families=db.query(Family).count()
    plans=dict(db.query(User.subscription_plan,func.count(User.id)).group_by(User.subscription_plan).all())
    imports=db.query(StatementImportBatch).count()
    failed_imports=db.query(StatementImportBatch).filter(
        StatementImportBatch.status.notin_(["completed","complete"])
    ).count()
    return {
        "users":users,
        "families":families,
        "plans":{"free":plans.get("free",0),"plus":plans.get("plus",0),"ai":plans.get("ai",0)},
        "statement_imports":imports,
        "statement_import_issues":failed_imports,
        "privacy_note":"Operational metadata only. Financial transaction contents are not exposed by this endpoint."
    }

@app.get("/nexus-admin/accounts")
def nexus_admin_accounts(
    q:str="",
    limit:int=Query(default=50,ge=1,le=200),
    x_nexus_admin_key:str|None=Header(default=None),
    db:Session=Depends(get_db)
):
    _require_nexus_admin(x_nexus_admin_key)
    query=db.query(User)
    term=(q or "").strip()
    if term:
        like=f"%{term}%"
        query=query.filter(or_(User.name.ilike(like),User.email.ilike(like)))
    rows=query.order_by(User.id.desc()).limit(limit).all()
    out=[]
    for u in rows:
        fam=db.get(Family,u.family_id)
        last_import=db.query(StatementImportBatch).filter(
            StatementImportBatch.family_id==u.family_id
        ).order_by(StatementImportBatch.id.desc()).first()
        out.append({
            "user_id":u.id,
            "name":u.name,
            "email":u.email,
            "family_id":u.family_id,
            "family_name":fam.name if fam else "",
            "role":u.role,
            "plan":u.subscription_plan or "free",
            "currency":fam.currency_code if fam else "INR",
            "last_statement_import_status":last_import.status if last_import else None,
            "last_statement_import_at":last_import.created_at if last_import else None
        })
    return out

@app.get("/")
def root():
    return {"name": "Nexus Family OS API", "status": "running", "version": "2.2.0"}

@app.get("/health")
def health():
    return {"status": "ok"}

@app.post("/auth/register")
def register(payload: RegisterRequest, db: Session = Depends(get_db)):
    if db.query(User).filter(User.email == payload.email.lower()).first():
        raise HTTPException(409, "Email already registered")
    currency=(payload.currency_code or "INR").upper()
    if currency not in {"INR","USD","GBP","EUR","AED"}:
        currency="INR"
    family = Family(name=payload.family_name,currency_code=currency)
    db.add(family); db.flush()
    user = User(name=payload.name, email=payload.email.lower(), password_hash=hash_password(payload.password),
                family_id=family.id, is_admin=True, role="admin")
    db.add(user); db.flush()
    db.add_all([Category(family_id=family.id, name=name) for name in DEFAULT_CATEGORIES])
    db.commit()
    return {"access_token": create_token(user.id), "token_type": "bearer",
            "user": {"id": user.id, "name": user.name, "family_id": family.id, "family_name": family.name, "role": "admin"}}

@app.post("/auth/login")
def login(payload: LoginRequest, db: Session = Depends(get_db)):
    user = db.query(User).filter(User.email == payload.email.lower()).first()
    if not user or not verify_password(payload.password, user.password_hash):
        raise HTTPException(401, "Invalid email or password")
    return {"access_token": create_token(user.id), "token_type": "bearer",
            "user": {"id": user.id, "name": user.name, "family_id": user.family_id, "role": user.role}}

@app.post("/auth/join-family")
def join_family(payload: JoinFamilyRequest, db: Session = Depends(get_db)):
    email = payload.email.lower()
    if db.query(User).filter(User.email == email).first():
        raise HTTPException(409, "Email already registered")
    inv = db.query(FamilyInvitation).filter(
        FamilyInvitation.invite_code == payload.invite_code.upper(),
        FamilyInvitation.email == email,
        FamilyInvitation.status == "pending").first()
    if not inv:
        raise HTTPException(404, "Valid invitation not found")
    user = User(name=payload.name, email=email, password_hash=hash_password(payload.password),
                family_id=inv.family_id, is_admin=(inv.role == "admin"), role=inv.role)
    db.add(user); db.flush()
    inv.status = "accepted"
    if inv.family_member_id:
        d=db.query(FamilyDependent).filter(
            FamilyDependent.id==inv.family_member_id,
            FamilyDependent.family_id==inv.family_id
        ).first()
        if d:
            d.linked_user_id=user.id
            user.name=d.name
            p=UserProfile(user_id=user.id,gender=d.gender,dob=d.dob,
                family_relationship=d.family_relationship,occupation_type=d.occupation_type,
                occupation_detail=d.occupation_detail,health_insurance_status=d.health_insurance_status,
                health_insurer=d.health_insurer,health_cover_amount=d.health_cover_amount,
                health_renewal_date=d.health_renewal_date)
            db.add(p)
    db.commit(); db.refresh(user)
    return {"access_token": create_token(user.id), "token_type": "bearer",
            "user": {"id": user.id, "name": user.name, "family_id": user.family_id, "role": user.role}}

@app.get("/me")
def me(user: User = Depends(current_user), db: Session = Depends(get_db)):
    family = db.get(Family, user.family_id)
    p = db.query(UserProfile).filter(UserProfile.user_id == user.id).first()
    age = None
    if p and p.dob:
        today = date.today()
        age = today.year - p.dob.year - ((today.month, today.day) < (p.dob.month, p.dob.day))
    return {"id": user.id, "name": user.name, "email": user.email, "family_id": user.family_id,
            "family_name": family.name if family else "", "currency_code": (family.currency_code if family else "INR"),
            "is_admin": user.is_admin, "role": user.role,
            "subscription_plan": (
                (family.subscription_plan if family and family.subscription_plan else None)
                or user.subscription_plan
                or "free"
            ).lower(),
            "personal_subscription_plan": (user.subscription_plan or "free").lower(),
            "family_subscription_plan": (
                family.subscription_plan if family and family.subscription_plan else "free"
            ).lower(),
            "profile_setup_completed": bool(user.profile_setup_completed),
            "member_setup_required": not bool(user.profile_setup_completed),
            "gender": p.gender if p else "", "dob": p.dob if p else None, "age": age,
            "relationship": p.family_relationship if p else "Family Member",
            "occupation_type": p.occupation_type if p else "",
            "occupation_detail": p.occupation_detail if p else "",
            "health_insurance_status": p.health_insurance_status if p else "Not specified",
            "health_insurer": p.health_insurer if p else "",
            "health_cover_amount": p.health_cover_amount if p else 0,
            "health_renewal_date": p.health_renewal_date if p else None,
            "photo_path": p.photo_path if p else "",
            "parent_user_id": p.parent_user_id if p else None,
            "spouse_user_id": p.spouse_user_id if p else None}

@app.put("/settings/currency")
def update_family_currency(
    payload:CurrencyUpdate,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    if not user.is_admin:
        raise HTTPException(403,"Only family admin can change family currency")
    code=(payload.currency_code or "").upper()
    if code not in {"INR","USD","GBP","EUR","AED"}:
        raise HTTPException(400,"Supported currencies: INR, USD, GBP, EUR, AED")
    family=db.get(Family,user.family_id)
    if not family: raise HTTPException(404,"Family not found")
    family.currency_code=code
    db.commit()
    return {"currency_code":code}

@app.get("/family/members")
def family_members(user: User = Depends(current_user), db: Session = Depends(get_db)):
    today=date.today()
    dependents=db.query(FamilyDependent).filter(FamilyDependent.family_id==user.family_id).order_by(FamilyDependent.id).all()
    linked_user_ids={d.linked_user_id for d in dependents if d.linked_user_id}

    out=[]
    # Login users not already represented by a linked family-person record.
    rows=db.query(User).filter(User.family_id==user.family_id).order_by(User.id).all()
    for r in rows:
        if r.id in linked_user_ids:
            continue
        state=db.query(FamilyMemberState).filter(FamilyMemberState.user_id==r.id,FamilyMemberState.family_id==user.family_id).first()
        if state and not state.is_active:
            continue
        p=db.query(UserProfile).filter(UserProfile.user_id==r.id).first()
        age=None
        if p and p.dob:
            age=today.year-p.dob.year-((today.month,today.day)<(p.dob.month,p.dob.day))
        out.append({
          "id":r.id,"member_key":f"user:{r.id}","account_type":"login","name":r.name,"email":r.email,
          "role":r.role,"is_admin":r.is_admin,"gender":p.gender if p else "","dob":p.dob if p else None,"age":age,
          "relationship":p.family_relationship if p else ("Self" if r.id==user.id else "Family Member"),
          "occupation_type":p.occupation_type if p else "","occupation_detail":p.occupation_detail if p else "",
          "health_insurance_status":p.health_insurance_status if p else "Not specified",
          "health_insurer":p.health_insurer if p else "","health_cover_amount":p.health_cover_amount if p else 0,
          "health_renewal_date":p.health_renewal_date if p else None,"photo_path":p.photo_path if p else "",
          "parent_member_key":f"user:{p.parent_user_id}" if p and p.parent_user_id else "",
          "spouse_member_key":f"user:{p.spouse_user_id}" if p and p.spouse_user_id else "",
          "linked_user_id":r.id,"login_status":"active","login_email":r.email
        })

    # Master family-person records. If linked to a login, expose that login on the same person.
    for d in dependents:
        pending_invite=db.query(FamilyInvitation).filter(
            FamilyInvitation.family_id==user.family_id,
            FamilyInvitation.family_member_id==d.id,
            FamilyInvitation.status=="pending"
        ).order_by(FamilyInvitation.id.desc()).first()
        age=None
        if d.dob:
            age=today.year-d.dob.year-((today.month,today.day)<(d.dob.month,d.dob.day))
        parent_key=d.parent_member_key or (f"user:{user.id}" if d.family_relationship in {"Son","Daughter"} else "")
        spouse_key=d.spouse_member_key or (f"user:{user.id}" if d.family_relationship=="Spouse" else "")
        linked=None
        if d.linked_user_id:
            linked=db.query(User).filter(User.id==d.linked_user_id,User.family_id==user.family_id).first()
        out.append({
          "id":d.id,"member_key":f"dependent:{d.id}","account_type":"family_member","name":d.name,
          "email":linked.email if linked else "","role":linked.role if linked else "family_member",
          "is_admin":linked.is_admin if linked else False,"gender":d.gender,"dob":d.dob,"age":age,
          "relationship":d.family_relationship,"occupation_type":d.occupation_type,"occupation_detail":d.occupation_detail,
          "health_insurance_status":d.health_insurance_status,"health_insurer":d.health_insurer,
          "health_cover_amount":d.health_cover_amount,"health_renewal_date":d.health_renewal_date,
          "photo_path":"","parent_member_key":parent_key,"spouse_member_key":spouse_key,
          "linked_user_id":d.linked_user_id,"login_status":"active" if linked else "not_invited",
          "login_email":linked.email if linked else ""
        })
    return out

@app.put("/profile")
def update_profile(payload: ProfileUpdate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    user.name = payload.name.strip()
    p = db.query(UserProfile).filter(UserProfile.user_id == user.id).first()
    if not p:
        p = UserProfile(user_id=user.id)
        db.add(p)
    values = payload.model_dump(exclude={"name"})
    p.family_relationship = values.pop("relationship", "Family Member")
    for key, value in values.items():
        setattr(p, key, value)
    user.profile_setup_completed=True
    db.commit()
    return {"message":"Profile updated","profile_setup_completed":True}


@app.put("/family/users/{member_user_id}/profile")
def admin_edit_login_member(member_user_id:int,payload:ProfileUpdate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    if not user.is_admin:
        raise HTTPException(status_code=403,detail="Only family admin can edit family members")
    member=db.query(User).filter(User.id==member_user_id,User.family_id==user.family_id).first()
    if not member:
        raise HTTPException(status_code=404,detail="Family member not found")
    member.name=payload.name.strip()
    p=db.query(UserProfile).filter(UserProfile.user_id==member.id).first()
    if not p:
        p=UserProfile(user_id=member.id);db.add(p)
    vals=payload.model_dump(exclude={"name"})
    rel=vals.pop("relationship","Family Member")
    p.family_relationship=rel
    if rel in {"Son","Daughter"} and not vals.get("parent_user_id"):
        vals["parent_user_id"]=user.id
    if rel=="Spouse" and not vals.get("spouse_user_id"):
        vals["spouse_user_id"]=user.id
    for k,v in vals.items():
        setattr(p,k,v)
    db.commit()
    return {"message":"Family member updated"}

def _detach_user_to_private_family(member:User,db:Session):
    """Detach cloud login from current family while preserving historic family transactions."""
    old_family_id=member.family_id
    old_family=db.get(Family,old_family_id)
    private_family=Family(
        name=f"{member.name or 'Nexus User'}'s Family",
        currency_code=(old_family.currency_code if old_family and old_family.currency_code else "INR")
    )
    db.add(private_family)
    db.flush()

    member.family_id=private_family.id
    member.role="admin"
    member.is_admin=True

    state=db.query(FamilyMemberState).filter(
        FamilyMemberState.user_id==member.id,
        FamilyMemberState.family_id==old_family_id
    ).first()
    if state:
        state.is_active=False
        state.removed_at=datetime.utcnow()

    db.query(FamilyInvitation).filter(
        FamilyInvitation.family_id==old_family_id,
        FamilyInvitation.email==member.email,
        FamilyInvitation.status!="accepted"
    ).update({"status":"cancelled"},synchronize_session=False)

    return private_family.id

@app.delete("/family/users/{member_user_id}/remove")
def remove_login_family_member(member_user_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    if not user.is_admin:
        raise HTTPException(status_code=403,detail="Only family admin can remove family members")
    if member_user_id==user.id:
        raise HTTPException(status_code=400,detail="You cannot remove your own admin account")

    member=db.query(User).filter(
        User.id==member_user_id,
        User.family_id==user.family_id
    ).first()
    if not member:
        raise HTTPException(status_code=404,detail="Family member not found")

    linked=db.query(FamilyDependent).filter(
        FamilyDependent.family_id==user.family_id,
        FamilyDependent.linked_user_id==member.id
    ).all()
    for d in linked:
        d.linked_user_id=None

    _detach_user_to_private_family(member,db)
    db.commit()
    return {
        "message":"Member removed and app access detached",
        "historical_records_preserved":True
    }


@app.post("/family/dependents")
def add_family_dependent(payload: FamilyDependentCreate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if not user.is_admin: raise HTTPException(status_code=403,detail="Only family admin can add family members")
    v=payload.model_dump();rel=v.pop("relationship")
    if not v.get("parent_member_key") and rel in {"Son","Daughter"}:
        v["parent_member_key"]=f"user:{user.id}"
    if not v.get("spouse_member_key") and rel=="Spouse":
        v["spouse_member_key"]=f"user:{user.id}"
    d=FamilyDependent(family_id=user.family_id,family_relationship=rel,**v);db.add(d);db.commit();db.refresh(d)
    return {"id":d.id,"message":"Family member added","member_key":f"dependent:{d.id}"}

@app.put("/family/dependents/{dependent_id}")
def edit_family_dependent(dependent_id:int,payload:FamilyDependentCreate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    if not user.is_admin: raise HTTPException(status_code=403,detail="Only family admin can edit family members")
    d=db.query(FamilyDependent).filter(FamilyDependent.id==dependent_id,FamilyDependent.family_id==user.family_id).first()
    if not d: raise HTTPException(status_code=404,detail="Family member not found")
    v=payload.model_dump();d.family_relationship=v.pop("relationship")
    for k,val in v.items():setattr(d,k,val)
    db.commit();return {"message":"Family member updated"}

@app.delete("/family/dependents/{dependent_id}")
def remove_family_dependent(dependent_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    if not user.is_admin:
        raise HTTPException(status_code=403,detail="Only family admin can remove family members")

    d=db.query(FamilyDependent).filter(
        FamilyDependent.id==dependent_id,
        FamilyDependent.family_id==user.family_id
    ).first()
    if not d:
        raise HTTPException(status_code=404,detail="Family member not found")

    linked_user=None
    if d.linked_user_id:
        linked_user=db.query(User).filter(
            User.id==d.linked_user_id,
            User.family_id==user.family_id
        ).first()

    db.query(FamilyInvitation).filter(
        FamilyInvitation.family_id==user.family_id,
        FamilyInvitation.family_member_id==d.id
    ).update(
        {"status":"cancelled","family_member_id":None},
        synchronize_session=False
    )

    d.linked_user_id=None
    db.flush()

    if linked_user:
        _detach_user_to_private_family(linked_user,db)

    db.delete(d)
    db.commit()
    return {
        "message":"Family member removed",
        "app_access_detached":bool(linked_user),
        "historical_records_preserved":True
    }


@app.get("/family/link-candidates")
def family_link_candidates(user:User=Depends(current_user),db:Session=Depends(get_db)):
    if not user.is_admin:
        raise HTTPException(status_code=403,detail="Only family admin can link accounts")
    linked_ids={x[0] for x in db.query(FamilyDependent.linked_user_id).filter(
        FamilyDependent.family_id==user.family_id,FamilyDependent.linked_user_id!=None).all()}
    rows=db.query(User).filter(User.family_id==user.family_id).order_by(User.name).all()
    return [{"id":r.id,"name":r.name,"email":r.email,"role":r.role}
            for r in rows if r.id not in linked_ids and r.id!=user.id]

@app.post("/family/dependents/{dependent_id}/link-account")
def link_family_member_account(dependent_id:int,payload:FamilyMemberLinkRequest,user:User=Depends(current_user),db:Session=Depends(get_db)):
    if not user.is_admin:
        raise HTTPException(status_code=403,detail="Only family admin can link accounts")
    d=db.query(FamilyDependent).filter(FamilyDependent.id==dependent_id,FamilyDependent.family_id==user.family_id).first()
    if not d:
        raise HTTPException(status_code=404,detail="Family member not found")
    u=db.query(User).filter(User.id==payload.user_id,User.family_id==user.family_id).first()
    if not u:
        raise HTTPException(status_code=404,detail="Login account not found")
    existing=db.query(FamilyDependent).filter(FamilyDependent.family_id==user.family_id,
        FamilyDependent.linked_user_id==u.id,FamilyDependent.id!=d.id).first()
    if existing:
        raise HTTPException(status_code=409,detail="This login is already linked to another family member")
    d.linked_user_id=u.id
    # Copy master profile details into login profile for consistency.
    p=db.query(UserProfile).filter(UserProfile.user_id==u.id).first()
    if not p:
        p=UserProfile(user_id=u.id);db.add(p)
    p.gender=d.gender;p.dob=d.dob;p.family_relationship=d.family_relationship
    p.occupation_type=d.occupation_type;p.occupation_detail=d.occupation_detail
    p.health_insurance_status=d.health_insurance_status;p.health_insurer=d.health_insurer
    p.health_cover_amount=d.health_cover_amount;p.health_renewal_date=d.health_renewal_date
    u.name=d.name
    db.commit()
    return {"message":"Login account linked to family member","member_id":d.id,"user_id":u.id}

@app.post("/family/dependents/{dependent_id}/invite")
def invite_family_member(dependent_id:int,payload:FamilyMemberInviteRequest,user:User=Depends(current_user),db:Session=Depends(get_db)):
    if not user.is_admin:
        raise HTTPException(status_code=403,detail="Only family admin can invite members")
    d=db.query(FamilyDependent).filter(FamilyDependent.id==dependent_id,FamilyDependent.family_id==user.family_id).first()
    if not d:
        raise HTTPException(status_code=404,detail="Family member not found")
    if d.linked_user_id:
        linked=db.query(User).filter(
            User.id==d.linked_user_id,
            User.family_id==user.family_id
        ).first()
        if linked:
            raise HTTPException(status_code=409,detail="This family member already has an active login")
        d.linked_user_id=None
        db.flush()
    email=payload.email.lower().strip()
    role=payload.role.lower()
    if role=='member': role='adult'
    if role not in VALID_ROLES:
        raise HTTPException(status_code=400,detail="Invalid role")
    existing_user=db.query(User).filter(User.email==email).first()
    if existing_user and existing_user.family_id==user.family_id:
        d.linked_user_id=existing_user.id
        existing_user.name=d.name
        existing_user.profile_setup_completed=False
        p=db.query(UserProfile).filter(UserProfile.user_id==existing_user.id).first()
        if not p:
            p=UserProfile(user_id=existing_user.id);db.add(p)
        p.gender=d.gender;p.dob=d.dob;p.family_relationship=d.family_relationship
        p.occupation_type=d.occupation_type;p.occupation_detail=d.occupation_detail
        db.commit()
        return {"message":"Existing login linked to family member","linked":True,"user_id":existing_user.id}
    inv=db.query(FamilyInvitation).filter(FamilyInvitation.family_id==user.family_id,
        FamilyInvitation.email==email,FamilyInvitation.status=="pending").first()
    if not inv:
        inv=FamilyInvitation(family_id=user.family_id,email=email,role=role,
            invite_code=secrets.token_hex(3).upper(),created_by=user.id,status="pending",
            family_member_id=d.id)
        db.add(inv);db.commit();db.refresh(inv)
    else:
        inv.family_member_id=d.id
        db.commit()
    return {"invite_code":inv.invite_code,"email":inv.email,"role":inv.role,"status":inv.status,
            "family_member_id":d.id,"message":"Invitation created for this family member"}

@app.post("/family/dependents/{dependent_id}/unlink-account")
def unlink_family_member_account(dependent_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    if not user.is_admin:
        raise HTTPException(status_code=403,detail="Only family admin can unlink accounts")
    d=db.query(FamilyDependent).filter(FamilyDependent.id==dependent_id,FamilyDependent.family_id==user.family_id).first()
    if not d:
        raise HTTPException(status_code=404,detail="Family member not found")
    d.linked_user_id=None;db.commit()
    return {"message":"Login unlinked; family profile retained"}

@app.get("/family-tree")
def family_tree(user: User = Depends(current_user), db: Session = Depends(get_db)):
    members=family_members(user,db)
    root_key=f"user:{user.id}"
    roots=[m["member_key"] for m in members if m.get("relationship")=="Self"]
    if not roots: roots=[root_key]
    return {"family_id":user.family_id,"root_key":roots[0],"members":members}

@app.post("/family/invitations")
def create_invitation(payload: InviteRequest, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if not user.is_admin: raise HTTPException(403, "Only a family admin can invite members")
    role = payload.role.lower()
    if role=='member': role='adult'
    if role not in VALID_ROLES: raise HTTPException(400, "Invalid role")
    email = payload.email.lower().strip()
    registered=db.query(User).filter(User.email == email).first()
    if registered and registered.family_id==user.family_id:
        raise HTTPException(409, "This person is already in your family")
    existing = db.query(FamilyInvitation).filter(FamilyInvitation.family_id == user.family_id,
        FamilyInvitation.email == email, FamilyInvitation.status == "pending").first()
    if existing:
        return {"invite_code": existing.invite_code, "email": existing.email, "role": existing.role, "status": existing.status}
    inv = FamilyInvitation(family_id=user.family_id, email=email, role=role,
                           invite_code=secrets.token_hex(3).upper(), created_by=user.id)
    db.add(inv); db.commit(); db.refresh(inv)
    return {"invite_code": inv.invite_code, "email": inv.email, "role": inv.role, "status": inv.status}

@app.post("/family/invitations/accept")
def accept_cloud_invitation(
    payload:CloudInviteAcceptRequest,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    code=(payload.invite_code or "").strip().upper()
    if not code:
        raise HTTPException(400,"Invite code is required")
    inv=db.query(FamilyInvitation).filter(
        FamilyInvitation.invite_code==code,
        FamilyInvitation.status=="pending"
    ).first()
    if not inv:
        raise HTTPException(404,"Valid invitation not found")
    if (inv.email or "").strip().lower() != (user.email or "").strip().lower():
        raise HTTPException(403,"This invitation was sent to a different email address")
    if user.family_id==inv.family_id:
        inv.status="accepted";db.commit()
        return {"message":"You are already in this family","family_id":inv.family_id}

    old_family_id=user.family_id
    user.family_id=inv.family_id
    user.role=inv.role
    user.is_admin=(inv.role=="admin")
    user.profile_setup_completed=False
    inv.status="accepted"

    if inv.family_member_id:
        d=db.query(FamilyDependent).filter(
            FamilyDependent.id==inv.family_member_id,
            FamilyDependent.family_id==inv.family_id
        ).first()
        if d:
            d.linked_user_id=user.id
            user.name=d.name
            p=db.query(UserProfile).filter(UserProfile.user_id==user.id).first()
            if not p:
                p=UserProfile(user_id=user.id);db.add(p)
            p.gender=d.gender;p.dob=d.dob;p.family_relationship=d.family_relationship
            p.occupation_type=d.occupation_type;p.occupation_detail=d.occupation_detail
            p.health_insurance_status=d.health_insurance_status;p.health_insurer=d.health_insurer
            p.health_cover_amount=d.health_cover_amount;p.health_renewal_date=d.health_renewal_date

    db.commit()
    return {"message":"Family invitation accepted","family_id":inv.family_id,
            "role":user.role,"previous_family_id":old_family_id}

@app.get("/family/invitations")
def invitations(user: User = Depends(current_user), db: Session = Depends(get_db)):
    if not user.is_admin: raise HTTPException(403, "Only a family admin can view invitations")
    rows = db.query(FamilyInvitation).filter(FamilyInvitation.family_id == user.family_id).order_by(FamilyInvitation.id.desc()).all()
    return [{"id": r.id, "email": r.email, "role": r.role, "invite_code": r.invite_code, "status": r.status} for r in rows]

@app.get("/categories")
def categories(user: User = Depends(current_user), db: Session = Depends(get_db)):
    rows = db.query(Category).filter(Category.family_id == user.family_id).order_by(Category.name).all()
    return [{"id": r.id, "name": r.name} for r in rows]

def resolve_paid_by(payload, user, db):
    paid_by = user
    if payload.paid_by_user_id is not None:
        paid_by = db.query(User).filter(User.id == payload.paid_by_user_id, User.family_id == user.family_id).first()
        if not paid_by: raise HTTPException(404, "Family member not found")
        if paid_by.id != user.id and not user.is_admin:
            raise HTTPException(403, "Only admin can enter an expense on behalf of another member")
    return paid_by

@app.post("/expenses")
def add_expense(payload: ExpenseCreate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if user.role == "viewer": raise HTTPException(403, "View-only members cannot add expenses")
    if payload.visibility not in VALID_VISIBILITY: raise HTTPException(400, "Invalid visibility")
    category = db.query(Category).filter(Category.id == payload.category_id, Category.family_id == user.family_id).first()
    if not category: raise HTTPException(404, "Category not found")
    paid_by = resolve_paid_by(payload, user, db)
    expense = Expense(family_id=user.family_id, user_id=paid_by.id, category_id=payload.category_id,
        amount=payload.amount, expense_date=payload.expense_date, payment_mode=payload.payment_mode,
        note=payload.note, visibility=payload.visibility, source=payload.source)
    db.add(expense); db.commit(); db.refresh(expense)
    return {"id": expense.id, "message": "Expense saved"}


def expense_analysis_data(
    month:str|None,
    user:User,
    db:Session
):
    month,start,end=_month_bounds(month)
    today=date.today()
    effective_end=min(end,today) if start.year==today.year and start.month==today.month else end
    visible=visible_expense_filter(user)

    rows=db.query(Expense).filter(
        Expense.family_id==user.family_id,
        visible,
        Expense.expense_date>=start,
        Expense.expense_date<=effective_end
    ).all()

    total=sum(float(x.amount or 0) for x in rows)
    days=max((effective_end-start).days+1,1)
    daily_avg=total/days

    category={}
    member={}
    payment={}
    for x in rows:
        cat=x.category.name if x.category else "Other"
        category[cat]=category.get(cat,0.0)+float(x.amount or 0)
        name=x.user.name if x.user else "Member"
        member[name]=member.get(name,0.0)+float(x.amount or 0)
        mode=x.payment_mode or "Other"
        payment[mode]=payment.get(mode,0.0)+float(x.amount or 0)

    prev_end=start-timedelta(days=1)
    prev_start=prev_end.replace(day=1)
    prev_total=float(db.query(func.coalesce(func.sum(Expense.amount),0)).filter(
        Expense.family_id==user.family_id,
        visible_expense_filter(user),
        Expense.expense_date>=prev_start,
        Expense.expense_date<=prev_end
    ).scalar() or 0)

    change_pct=None if prev_total<=0 else ((total-prev_total)/prev_total*100)
    cat_rows=[
        {"category":k,"amount":v,"percent":(v/total*100 if total else 0)}
        for k,v in sorted(category.items(),key=lambda x:x[1],reverse=True)
    ]
    member_rows=[
        {"member":k,"amount":v,"percent":(v/total*100 if total else 0)}
        for k,v in sorted(member.items(),key=lambda x:x[1],reverse=True)
    ]
    payment_rows=[
        {"payment_mode":k,"amount":v,"percent":(v/total*100 if total else 0)}
        for k,v in sorted(payment.items(),key=lambda x:x[1],reverse=True)
    ]
    return {
        "month":month,
        "period_start":start,
        "period_end":effective_end,
        "total":total,
        "transaction_count":len(rows),
        "daily_average":daily_avg,
        "previous_month_total":prev_total,
        "change_pct":change_pct,
        "top_category":cat_rows[0]["category"] if cat_rows else None,
        "top_category_amount":cat_rows[0]["amount"] if cat_rows else 0,
        "by_category":cat_rows,
        "by_member":member_rows,
        "by_payment_mode":payment_rows
    }

@app.get("/expense-analysis")
def expense_analysis(
    month:str|None=None,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    return expense_analysis_data(month,user,db)

def _build_expense_analysis_pdf(summary:dict,family_name:str,currency_code:str="INR"):
    from reportlab.lib import colors
    from reportlab.lib.pagesizes import A4
    from reportlab.lib.styles import getSampleStyleSheet,ParagraphStyle
    from reportlab.lib.units import mm
    from reportlab.platypus import SimpleDocTemplate,Paragraph,Spacer,Table,TableStyle

    buffer=io.BytesIO()
    doc=SimpleDocTemplate(
        buffer,pagesize=A4,
        rightMargin=15*mm,leftMargin=15*mm,topMargin=14*mm,bottomMargin=14*mm)
    styles=getSampleStyleSheet()
    title=ParagraphStyle("et",parent=styles["Title"],fontName="Helvetica-Bold",
        fontSize=19,leading=22,textColor=colors.HexColor("#172033"))
    h=ParagraphStyle("eh",parent=styles["Heading2"],fontName="Helvetica-Bold",
        fontSize=12,leading=15,textColor=colors.HexColor("#172033"),spaceBefore=8,spaceAfter=5)
    n=ParagraphStyle("en",parent=styles["Normal"],fontSize=9,leading=12)
    sub=ParagraphStyle("es",parent=n,textColor=colors.HexColor("#687386"))

    code=(currency_code or "INR").upper()
    def money(v):
        return f"{code} {float(v or 0):,.0f}"

    def table(rows):
        data=[[Paragraph(str(a),n),Paragraph(str(b),ParagraphStyle(
            "ev",parent=n,fontName="Helvetica-Bold",alignment=2))] for a,b in rows]
        x=Table(data,colWidths=[100*mm,64*mm],hAlign="LEFT")
        x.setStyle(TableStyle([
            ("BACKGROUND",(0,0),(-1,-1),colors.HexColor("#F7F9FC")),
            ("BOX",(0,0),(-1,-1),0.35,colors.HexColor("#E2E7EF")),
            ("INNERGRID",(0,0),(-1,-1),0.2,colors.HexColor("#E6EBF2")),
            ("LEFTPADDING",(0,0),(-1,-1),7),("RIGHTPADDING",(0,0),(-1,-1),7),
            ("TOPPADDING",(0,0),(-1,-1),6),("BOTTOMPADDING",(0,0),(-1,-1),6),
        ]))
        return x

    change=summary.get("change_pct")
    change_text="No prior-month comparison" if change is None else f"{float(change):+.1f}% vs previous month"
    story=[
        Paragraph("Nexus Expense Analysis",title),
        Paragraph(
            f"{family_name} | {summary['month']} | through {summary['period_end']}",sub),
        Spacer(1,4*mm),
        Paragraph("At a glance",h),
        table([
            ("Total expenses",money(summary["total"])),
            ("Transactions",summary["transaction_count"]),
            ("Daily average",money(summary["daily_average"])),
            ("Top category",summary.get("top_category") or "—"),
            ("Month comparison",change_text),
        ]),
    ]

    if summary["by_category"]:
        story += [
            Paragraph("Expense by category",h),
            table([
                (f"{x['category']} ({float(x['percent']):.1f}%)",money(x["amount"]))
                for x in summary["by_category"][:12]
            ])
        ]
    if summary["by_member"]:
        story += [
            Paragraph("Expense by family member",h),
            table([
                (f"{x['member']} ({float(x['percent']):.1f}%)",money(x["amount"]))
                for x in summary["by_member"][:12]
            ])
        ]
    if summary["by_payment_mode"]:
        story += [
            Paragraph("Expense by payment mode",h),
            table([
                (f"{x['payment_mode']} ({float(x['percent']):.1f}%)",money(x["amount"]))
                for x in summary["by_payment_mode"][:12]
            ])
        ]

    story += [
        Spacer(1,4*mm),
        Paragraph(
            "This report summarizes recorded Nexus expenses for the selected month. "
            "It is intended for household spending review and budgeting decisions.",sub)
    ]
    doc.build(story)
    return buffer.getvalue()

@app.get("/expense-analysis.pdf")
def expense_analysis_pdf(
    month:str|None=None,
    currency_code:str="INR",
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    summary=expense_analysis_data(month,user,db)
    family=db.get(Family,user.family_id)
    pdf=_build_expense_analysis_pdf(
        summary,family.name if family else "Family",currency_code)
    return Response(
        content=pdf,
        media_type="application/pdf",
        headers={"Content-Disposition":f'attachment; filename="nexus-expense-analysis-{summary["month"]}.pdf"'}
    )

@app.get("/expenses")
def list_expenses(
    user: User = Depends(current_user), db: Session = Depends(get_db),
    member_id: int | None = None, category_id: int | None = None,
    payment_mode: str | None = None,
    date_from: date | None = None, date_to: date | None = None,
    q: str | None = None
):
    query = db.query(Expense).filter(Expense.family_id == user.family_id, visible_expense_filter(user))
    if member_id: query = query.filter(Expense.user_id == member_id)
    if category_id: query = query.filter(Expense.category_id == category_id)
    if payment_mode: query = query.filter(Expense.payment_mode == payment_mode)
    if date_from: query = query.filter(Expense.expense_date >= date_from)
    if date_to: query = query.filter(Expense.expense_date <= date_to)
    if q:
        like = f"%{q}%"
        query = query.join(Category, Expense.category_id == Category.id).filter(or_(Expense.note.ilike(like), Category.name.ilike(like)))
    rows = query.order_by(Expense.expense_date.desc(), Expense.id.desc()).limit(500).all()
    return [serialize_expense(r) for r in rows]

@app.put("/expenses/{expense_id}")
def update_expense(expense_id: int, payload: ExpenseUpdate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    row = db.query(Expense).filter(Expense.id == expense_id, Expense.family_id == user.family_id).first()
    if not row: raise HTTPException(404, "Expense not found")
    if row.user_id != user.id: raise HTTPException(403, "You can edit only your own expense")
    category = db.query(Category).filter(Category.id == payload.category_id, Category.family_id == user.family_id).first()
    if not category: raise HTTPException(404, "Category not found")
    paid_by = resolve_paid_by(payload, user, db)
    row.user_id = paid_by.id; row.category_id = payload.category_id; row.amount = payload.amount
    row.expense_date = payload.expense_date; row.payment_mode = payload.payment_mode
    row.note = payload.note; row.visibility = payload.visibility; row.source = payload.source
    db.commit()
    return {"message": "Expense updated"}

@app.delete("/expenses/{expense_id}")
def delete_expense(expense_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    row = db.query(Expense).filter(Expense.id == expense_id, Expense.family_id == user.family_id).first()
    if not row: raise HTTPException(404, "Expense not found")
    if row.user_id != user.id: raise HTTPException(403, "You can delete only your own expense")
    db.delete(row); db.commit()
    return {"message": "Expense deleted"}


@app.get("/budget-plan-suggestion")
def budget_plan_suggestion(user: User = Depends(current_user), db: Session = Depends(get_db)):
    today = date.today()
    month_start = today.replace(day=1)
    days_elapsed = max(today.day, 1)
    days_in_month = calendar.monthrange(today.year, today.month)[1]

    # 1) Fixed/known recurring commitments.
    rq = db.query(RecurringExpense).filter(
        RecurringExpense.family_id == user.family_id,
        RecurringExpense.is_active == True,
        RecurringExpense.frequency == "monthly"
    )
    if user.is_admin:
        rq = rq.filter(or_(RecurringExpense.visibility=="family", RecurringExpense.visibility=="admin", RecurringExpense.user_id==user.id))
    else:
        rq = rq.filter(or_(RecurringExpense.visibility=="family", RecurringExpense.user_id==user.id))
    recurring = rq.all()

    recurring_items = [{
        "id": r.id,
        "title": r.title,
        "category": r.category.name,
        "amount": float(r.amount),
        "due_day": r.due_day,
        "payment_mode": r.payment_mode,
        "member": r.user.name
    } for r in recurring]
    recurring_total = sum(x["amount"] for x in recurring_items)

    # 2) Current-month non-recurring actuals, projected to month end.
    exp_filter = visible_expense_filter(user)
    variable_rows = db.query(
        Category.name, func.coalesce(func.sum(Expense.amount), 0)
    ).join(Expense, Expense.category_id == Category.id).filter(
        Expense.family_id == user.family_id,
        exp_filter,
        Expense.expense_date >= month_start,
        Expense.expense_date <= today,
        Expense.source != "recurring"
    ).group_by(Category.name).all()

    variable_actual_by_category = {name: float(amount or 0) for name, amount in variable_rows}
    variable_projection_by_category = {
        name: round(amount / days_elapsed * days_in_month, 2)
        for name, amount in variable_actual_by_category.items()
    }

    # 3) Recurring commitment grouped by category.
    recurring_by_category = {}
    for x in recurring_items:
        recurring_by_category.setdefault(x["category"], 0.0)
        recurring_by_category[x["category"]] += x["amount"]

    # 4) Suggested category budgets = recurring allocation + projected other spend.
    all_categories = sorted(set(recurring_by_category) | set(variable_projection_by_category))
    category_breakup = []
    for cat in all_categories:
        fixed = round(recurring_by_category.get(cat, 0.0), 2)
        other = round(variable_projection_by_category.get(cat, 0.0), 2)
        category_breakup.append({
            "category": cat,
            "recurring": fixed,
            "other_monthly": other,
            "suggested_budget": round(fixed + other, 2)
        })

    other_monthly_total = round(sum(x["other_monthly"] for x in category_breakup), 2)

    # 5) Suggested budget by actual app user.
    # Each user's recommended budget always includes their recurring commitments
    # PLUS their projected non-recurring spending allowance.
    recurring_by_user={}
    for r in recurring:
        recurring_by_user.setdefault(int(r.user_id),0.0)
        recurring_by_user[int(r.user_id)]+=float(r.amount)

    variable_user_rows=db.query(
        User.id, User.name, func.coalesce(func.sum(Expense.amount),0)
    ).join(Expense,Expense.user_id==User.id).filter(
        Expense.family_id==user.family_id,
        exp_filter,
        Expense.expense_date>=month_start,
        Expense.expense_date<=today,
        Expense.source!="recurring"
    ).group_by(User.id,User.name).all()
    variable_by_user={
        int(uid):{"name":name,"actual":float(amount or 0)}
        for uid,name,amount in variable_user_rows
    }

    family_users=db.query(User).filter(User.family_id==user.family_id).order_by(User.name).all()
    existing_member_budgets={
        int(b.scope_id):float(b.amount)
        for b in db.query(Budget).filter(
            Budget.family_id==user.family_id,
            Budget.month==today.strftime("%Y-%m"),
            Budget.scope_type=="member",
            Budget.scope_id!=None
        ).all()
    }

    member_suggestions=[]
    for u in family_users:
        fixed=round(recurring_by_user.get(int(u.id),0.0),2)
        actual=float(variable_by_user.get(int(u.id),{}).get("actual",0.0))
        flexible=round(actual/days_elapsed*days_in_month,2) if actual>0 else 0.0
        total=round(fixed+flexible,2)
        current=float(existing_member_budgets.get(int(u.id),0.0))
        if total>0 or current>0:
            member_suggestions.append({
                "member_id":int(u.id),"member":u.name,
                "recurring":fixed,
                "flexible_allowance":flexible,
                "suggested_budget":total,
                "current_budget":current
            })

    suggested_family_budget=round(sum(x["suggested_budget"] for x in member_suggestions),2)
    # If there are no user-level rows yet, fall back to family calculation.
    if suggested_family_budget<=0:
        suggested_family_budget=round(recurring_total+other_monthly_total,2)

    return {
        "month": today.strftime("%Y-%m"),
        "recurring_total": round(recurring_total, 2),
        "other_monthly_total": other_monthly_total,
        "suggested_family_budget": suggested_family_budget,
        "recurring_items": recurring_items,
        "category_breakup": category_breakup,
        "member_suggestions": member_suggestions,
        "method": "Nexus automatically includes recurring commitments, then adds projected flexible spending from the current run-rate",
        "days_elapsed": days_elapsed,
        "days_in_month": days_in_month
    }

@app.post("/budget-plan-confirm")
def budget_plan_confirm(payload: AutoBudgetConfirm, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if not user.is_admin:
        raise HTTPException(403, "Only family admin can confirm the family budget")

    # Family budget
    family_row = db.query(Budget).filter(
        Budget.family_id == user.family_id,
        Budget.month == payload.month,
        Budget.scope_type == "family",
        Budget.scope_id == None,
        Budget.scope_key == None
    ).first()
    if family_row:
        family_row.amount = payload.family_total
    else:
        db.add(Budget(
            family_id=user.family_id, month=payload.month, scope_type="family",
            scope_id=None, scope_key=None, amount=payload.family_total, created_by=user.id
        ))

    # Confirm Nexus suggested user budgets in the same approval.
    for user_id_text, amount in payload.member_totals.items():
        try:
            member_id=int(user_id_text)
        except Exception:
            continue
        if amount<=0:
            continue
        member=db.query(User).filter(User.id==member_id,User.family_id==user.family_id).first()
        if not member:
            continue
        row=db.query(Budget).filter(
            Budget.family_id==user.family_id,
            Budget.month==payload.month,
            Budget.scope_type=="member",
            Budget.scope_id==member_id,
            Budget.scope_key==None
        ).first()
        if row:
            row.amount=amount
        else:
            db.add(Budget(
                family_id=user.family_id,month=payload.month,
                scope_type="member",scope_id=member_id,scope_key=None,
                amount=amount,created_by=user.id
            ))

    # Confirm suggested category budgets by category name.
    for cat_name, amount in payload.category_totals.items():
        cat = db.query(Category).filter(
            Category.family_id == user.family_id,
            Category.name == cat_name
        ).first()
        if not cat or amount <= 0:
            continue
        row = db.query(Budget).filter(
            Budget.family_id == user.family_id,
            Budget.month == payload.month,
            Budget.scope_type == "category",
            Budget.scope_id == cat.id,
            Budget.scope_key == None
        ).first()
        if row:
            row.amount = amount
        else:
            db.add(Budget(
                family_id=user.family_id, month=payload.month,
                scope_type="category", scope_id=cat.id, scope_key=None,
                amount=amount, created_by=user.id
            ))
    db.commit()
    return {"message": "Automated monthly budget confirmed"}

@app.get("/budgets")
def list_budgets(month: str, user: User = Depends(current_user), db: Session = Depends(get_db)):
    rows = db.query(Budget).filter(Budget.family_id == user.family_id, Budget.month == month).order_by(Budget.scope_type, Budget.id).all()
    return [{"id": r.id, "month": r.month, "scope_type": r.scope_type, "scope_id": r.scope_id, "scope_key": r.scope_key, "amount": r.amount} for r in rows]

@app.post("/budgets")
def upsert_budget(payload: BudgetUpsert, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if not user.is_admin: raise HTTPException(403, "Only family admin can manage budgets")
    if payload.scope_type not in VALID_BUDGET_SCOPE: raise HTTPException(400, "Invalid budget scope")
    if payload.scope_type == "category":
        if not payload.scope_id or not db.query(Category).filter(Category.id == payload.scope_id, Category.family_id == user.family_id).first():
            raise HTTPException(404, "Category not found")
    if payload.scope_type == "member":
        if not payload.scope_id or not db.query(User).filter(User.id == payload.scope_id, User.family_id == user.family_id).first():
            raise HTTPException(404, "Member not found")
    if payload.scope_type == "payment_mode":
        if not payload.scope_key or not payload.scope_key.strip():
            raise HTTPException(400, "Payment mode required")
    scope_id = payload.scope_id if payload.scope_type in {"category", "member"} else None
    scope_key = payload.scope_key.strip() if payload.scope_type == "payment_mode" and payload.scope_key else None
    row = db.query(Budget).filter(Budget.family_id == user.family_id, Budget.month == payload.month,
        Budget.scope_type == payload.scope_type, Budget.scope_id == scope_id, Budget.scope_key == scope_key).first()
    if row: row.amount = payload.amount
    else:
        row = Budget(family_id=user.family_id, month=payload.month, scope_type=payload.scope_type,
                     scope_id=scope_id, scope_key=scope_key, amount=payload.amount, created_by=user.id)
        db.add(row)
    db.commit(); db.refresh(row)
    return {"id": row.id, "message": "Budget saved"}

@app.delete("/budgets/{budget_id}")
def delete_budget(budget_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if not user.is_admin: raise HTTPException(403, "Only family admin can manage budgets")
    row = db.query(Budget).filter(Budget.id == budget_id, Budget.family_id == user.family_id).first()
    if not row: raise HTTPException(404, "Budget not found")
    db.delete(row); db.commit()
    return {"message": "Budget deleted"}



@app.post("/incomes")
def add_income(payload: IncomeCreate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if user.role == "viewer": raise HTTPException(403, "View-only members cannot add income")
    if payload.visibility not in VALID_VISIBILITY: raise HTTPException(400, "Invalid visibility")
    row = Income(family_id=user.family_id, user_id=user.id, amount=payload.amount,
        income_date=payload.income_date, source_name=payload.source_name,
        income_type=payload.income_type, payment_mode=payload.payment_mode,
        note=payload.note, visibility=payload.visibility)
    db.add(row); db.commit(); db.refresh(row)
    return {"id": row.id, "message": "Income saved"}

@app.get("/incomes")
def list_incomes(user: User = Depends(current_user), db: Session = Depends(get_db)):
    q = db.query(Income).filter(Income.family_id == user.family_id)
    if user.is_admin:
        q = q.filter(or_(Income.visibility == "family", Income.visibility == "admin", Income.user_id == user.id))
    else:
        q = q.filter(or_(Income.visibility == "family", Income.user_id == user.id))
    rows=q.order_by(Income.income_date.desc(),Income.id.desc()).limit(300).all()
    return [{"id":r.id,"amount":r.amount,"income_date":r.income_date,"source_name":r.source_name,
             "income_type":r.income_type,"payment_mode":r.payment_mode,"note":r.note,
             "visibility":r.visibility,"member":r.user.name,"member_id":r.user_id} for r in rows]

@app.delete("/incomes/{income_id}")
def delete_income(income_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(Income).filter(Income.id==income_id,Income.family_id==user.family_id).first()
    if not row: raise HTTPException(404,"Income not found")
    if row.user_id != user.id: raise HTTPException(403,"You can delete only your own income")
    db.delete(row);db.commit();return {"message":"Income deleted"}


@app.get("/income-reconciliation-summary")
def income_reconciliation_summary(
    month:str|None=None,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    month,start,end=_month_bounds(month)
    incomes=_monthly_income_rows(user,db,start,end)
    recorded=sum(float(x.amount) for x in incomes)
    income_ids={x.id for x in incomes}

    q=db.query(StatementTransaction).filter(
        StatementTransaction.family_id==user.family_id,
        StatementTransaction.txn_date>=start,
        StatementTransaction.txn_date<=end,
        StatementTransaction.credit>0
    )
    if not user.is_admin:
        account_ids=[x.id for x in db.query(FinancialAccount).filter(
            FinancialAccount.family_id==user.family_id,
            FinancialAccount.user_id==user.id
        ).all()]
        q=q.filter(StatementTransaction.account_id.in_(account_ids or [-1]))
    credits=q.all()
    bank_credits=sum(float(x.credit or 0) for x in credits)
    matched_existing=sum(float(x.credit or 0) for x in credits if x.status=="matched_income")
    created_from_bank=sum(float(x.credit or 0) for x in credits if x.status=="created_income")
    excluded=sum(float(x.credit or 0) for x in credits if x.status in {"transfer","loan_received","ignored"})
    unmatched=sum(float(x.credit or 0) for x in credits if x.status in {"unmatched","transfer_candidate"})
    matched_ids={x.matched_income_id for x in credits if x.matched_income_id}
    manual_unmatched=sum(float(x.amount) for x in incomes if x.id not in matched_ids)
    return {
        "month":month,
        "recorded_income":recorded,
        "bank_credits":bank_credits,
        "matched_existing":matched_existing,
        "created_from_bank":created_from_bank,
        "excluded_credits":excluded,
        "unmatched_bank_credits":unmatched,
        "manual_income_not_bank_matched":manual_unmatched,
        "recognized_income":recorded,
        "status":"review_needed" if unmatched>0 else "reconciled"
    }

def _financial_year_for(d:date):
    if d.month>=4:
        return f"{d.year}-{str(d.year+1)[-2:]}"
    return f"{d.year-1}-{str(d.year)[-2:]}"

@app.get("/tax-center")
def tax_center(
    financial_year:str|None=None,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    fy=financial_year or _financial_year_for(date.today())
    try:
        start_year=int(fy.split("-")[0])
    except Exception:
        raise HTTPException(400,"financial_year must look like 2026-27")
    start=date(start_year,4,1); end=date(start_year+1,3,31)
    incomes=_monthly_income_rows(user,db,start,end)
    by_type={}
    gross=0.0
    for x in incomes:
        gross+=float(x.amount)
        by_type[x.income_type]=by_type.get(x.income_type,0.0)+float(x.amount)
    profile=db.query(TaxProfile).filter(
        TaxProfile.family_id==user.family_id,
        TaxProfile.user_id==user.id,
        TaxProfile.financial_year==fy
    ).order_by(TaxProfile.id.desc()).first()
    reserve_percent=0.0 if profile is None else float(profile.tax_reserve_percent or 0)

    current_month_start=date(date.today().year,date.today().month,1)
    current_month_income=sum(float(x.amount) for x in incomes if x.income_date>=current_month_start and x.income_date<=date.today())
    current_month_provision=current_month_income*reserve_percent/100.0
    fy_provision=gross*reserve_percent/100.0

    return {
        "financial_year":fy,
        "gross_recorded_income":gross,
        "income_by_type":[{"type":k,"amount":v} for k,v in sorted(by_type.items(),key=lambda x:x[1],reverse=True)],
        "tax_reserve_percent":reserve_percent,
        "current_month_income":current_month_income,
        "current_month_tax_provision":current_month_provision,
        "financial_year_tax_provision":fy_provision,
        "calculation_status":"percentage_provision",
        "message":"Nexus deducts the percentage you choose from recognized income before calculating monthly surplus. Tax filing/ITR features are intentionally outside the core product."
    }

@app.post("/tax-center")
def save_tax_center(
    payload:TaxProfileUpsert,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    row=db.query(TaxProfile).filter(
        TaxProfile.family_id==user.family_id,
        TaxProfile.user_id==user.id,
        TaxProfile.financial_year==payload.financial_year
    ).first()
    if row is None:
        row=TaxProfile(
            family_id=user.family_id,user_id=user.id,
            financial_year=payload.financial_year
        )
        db.add(row)
    # Core product uses percentage-only tax provision. Legacy tax fields remain in
    # storage for backward compatibility but are no longer part of monthly planning.
    row.tax_regime="simple_percent"
    row.tds_paid=0
    row.advance_tax_paid=0
    row.self_assessment_paid=0
    row.manual_tax_reserve=0
    row.tax_reserve_mode="percent"
    row.tax_reserve_percent=payload.tax_reserve_percent
    row.note=""
    db.commit();db.refresh(row)
    return {"id":row.id,"message":"Tax profile saved"}


@app.get("/tax-deductions")
def list_tax_deductions(
    financial_year:str|None=None,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    fy=financial_year or _financial_year_for(date.today())
    q=db.query(TaxDeductionRecord).filter(
        TaxDeductionRecord.family_id==user.family_id,
        TaxDeductionRecord.user_id==user.id,
        TaxDeductionRecord.financial_year==fy
    )
    rows=q.order_by(TaxDeductionRecord.record_date.desc(),TaxDeductionRecord.id.desc()).all()
    return [{
        "id":r.id,"financial_year":r.financial_year,"record_type":r.record_type,
        "category":r.category,"section_code":r.section_code,"amount":r.amount,
        "record_date":r.record_date,"note":r.note
    } for r in rows]

@app.post("/tax-deductions")
def add_tax_deduction(
    payload:TaxDeductionCreate,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    if payload.record_type not in {"deduction","investment","expense","other"}:
        raise HTTPException(400,"Invalid tax record type")
    row=TaxDeductionRecord(
        family_id=user.family_id,user_id=user.id,financial_year=payload.financial_year,
        record_type=payload.record_type,category=payload.category.strip(),
        section_code=payload.section_code.strip(),amount=payload.amount,
        record_date=payload.record_date,note=payload.note.strip()
    )
    db.add(row);db.commit();db.refresh(row)
    return {"id":row.id,"message":"Tax record saved"}

@app.delete("/tax-deductions/{record_id}")
def delete_tax_deduction(
    record_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)
):
    row=db.query(TaxDeductionRecord).filter(
        TaxDeductionRecord.id==record_id,
        TaxDeductionRecord.family_id==user.family_id,
        TaxDeductionRecord.user_id==user.id
    ).first()
    if not row: raise HTTPException(404,"Tax record not found")
    db.delete(row);db.commit()
    return {"message":"Tax record deleted"}

@app.get("/itr-readiness")
def itr_readiness(
    financial_year:str|None=None,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    tc=tax_center(financial_year,user,db)
    fy=tc["financial_year"]
    records=list_tax_deductions(fy,user,db)
    totals={}
    for r in records:
        key=r["record_type"]
        totals[key]=totals.get(key,0.0)+float(r["amount"])
    return {
        "financial_year":fy,
        "taxpayer_type":tc.get("taxpayer_type","salary"),
        "gross_recorded_income":tc["gross_recorded_income"],
        "income_by_type":tc["income_by_type"],
        "tax_paid_total":tc["tax_paid_total"],
        "tax_provision":tc["current_month_tax_provision"],
        "records":records,
        "record_totals":totals,
        "ready_to_prepare":len(records)>0 and tc["gross_recorded_income"]>0,
        "message":"Nexus has assembled income, tax-paid and deduction/investment records. Final ITR field mapping requires the versioned tax-year rule engine and form schema."
    }

@app.post("/recurring-expenses")
def add_recurring(payload:RecurringExpenseCreate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    if user.role=="viewer": raise HTTPException(403,"View-only members cannot add recurring expenses")
    cat=db.query(Category).filter(Category.id==payload.category_id,Category.family_id==user.family_id).first()
    if not cat: raise HTTPException(404,"Category not found")
    row=RecurringExpense(family_id=user.family_id,user_id=user.id,category_id=payload.category_id,
        title=payload.title,amount=payload.amount,frequency=payload.frequency,due_day=payload.due_day,
        payment_mode=payload.payment_mode,visibility=payload.visibility,is_active=True)
    db.add(row);db.commit();db.refresh(row);return {"id":row.id,"message":"Recurring expense saved"}

@app.put("/recurring-expenses/{item_id}")
def update_recurring(item_id:int,payload:RecurringExpenseCreate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(RecurringExpense).filter(RecurringExpense.id==item_id,RecurringExpense.family_id==user.family_id).first()
    if not row: raise HTTPException(404,"Recurring expense not found")
    if row.user_id!=user.id: raise HTTPException(403,"You can edit only your own recurring expense")
    cat=db.query(Category).filter(Category.id==payload.category_id,Category.family_id==user.family_id).first()
    if not cat: raise HTTPException(404,"Category not found")
    row.category_id=payload.category_id;row.title=payload.title;row.amount=payload.amount
    row.frequency=payload.frequency;row.due_day=payload.due_day;row.payment_mode=payload.payment_mode
    row.visibility=payload.visibility
    db.commit();return {"message":"Recurring expense updated"}

@app.get("/recurring-expenses")
def recurring_list(user:User=Depends(current_user),db:Session=Depends(get_db)):
    q=db.query(RecurringExpense).filter(RecurringExpense.family_id==user.family_id)
    if user.is_admin:
        q=q.filter(or_(RecurringExpense.visibility=="family",RecurringExpense.visibility=="admin",RecurringExpense.user_id==user.id))
    else:
        q=q.filter(or_(RecurringExpense.visibility=="family",RecurringExpense.user_id==user.id))
    rows=q.order_by(RecurringExpense.due_day).all()
    month=date.today().strftime("%Y-%m")
    out=[]
    for r in rows:
        pay=db.query(RecurringPayment).filter(
            RecurringPayment.family_id==user.family_id,
            RecurringPayment.recurring_expense_id==r.id,
            RecurringPayment.month==month,
            RecurringPayment.status=="paid"
        ).order_by(RecurringPayment.id.desc()).first()
        status="paid" if pay else ("overdue" if r.frequency=="monthly" and date.today().day>r.due_day else "pending")
        out.append({
            "id":r.id,"title":r.title,"amount":r.amount,"frequency":r.frequency,"due_day":r.due_day,
            "payment_mode":r.payment_mode,"visibility":r.visibility,"is_active":r.is_active,
            "category":r.category.name,"category_id":r.category_id,"member":r.user.name,"member_id":r.user_id,
            "status":status,
            "payment_id":pay.id if pay else None,
            "paid_date":pay.paid_date if pay else None,
            "paid_amount":pay.paid_amount if pay else None
        })
    return out

@app.post("/recurring-expenses/{item_id}/mark-paid")
def mark_recurring_paid(item_id:int,payload:RecurringPaymentCreate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(RecurringExpense).filter(
        RecurringExpense.id==item_id,
        RecurringExpense.family_id==user.family_id
    ).first()
    if not row: raise HTTPException(404,"Recurring expense not found")
    if row.user_id != user.id:
        raise HTTPException(403,"Only the commitment owner can mark it paid")
    month=payload.paid_date.strftime("%Y-%m")
    existing=db.query(RecurringPayment).filter(
        RecurringPayment.family_id==user.family_id,
        RecurringPayment.recurring_expense_id==row.id,
        RecurringPayment.month==month,
        RecurringPayment.status=="paid"
    ).first()
    if existing:
        raise HTTPException(409,"This recurring commitment is already marked paid for this month")
    paid_amount=float(payload.paid_amount or row.amount)
    expense=Expense(
        family_id=user.family_id,
        user_id=row.user_id,
        category_id=row.category_id,
        amount=paid_amount,
        expense_date=payload.paid_date,
        payment_mode=(payload.payment_mode or row.payment_mode),
        note=f"Recurring: {row.title}",
        visibility=row.visibility,
        source="recurring"
    )
    db.add(expense);db.flush()
    payment=RecurringPayment(
        family_id=user.family_id,
        recurring_expense_id=row.id,
        expense_id=expense.id,
        paid_by_user_id=user.id,
        month=month,
        paid_date=payload.paid_date,
        paid_amount=paid_amount,
        status="paid",
        source=payload.source
    )
    db.add(payment);db.commit();db.refresh(payment)
    return {"message":"Recurring commitment marked paid","payment_id":payment.id,"expense_id":expense.id}

@app.post("/recurring-payments/{payment_id}/undo")
def undo_recurring_payment(payment_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    pay=db.query(RecurringPayment).filter(
        RecurringPayment.id==payment_id,
        RecurringPayment.family_id==user.family_id,
        RecurringPayment.status=="paid"
    ).first()
    if not pay: raise HTTPException(404,"Recurring payment not found")
    recurring=db.query(RecurringExpense).filter(RecurringExpense.id==pay.recurring_expense_id).first()
    if recurring and recurring.user_id != user.id:
        raise HTTPException(403,"Only the commitment owner can undo this payment")
    if pay.expense_id:
        exp=db.query(Expense).filter(Expense.id==pay.expense_id,Expense.family_id==user.family_id).first()
        if exp: db.delete(exp)
    pay.status="undone"
    db.commit()
    return {"message":"Recurring payment undone"}

@app.get("/recurring-expenses/{item_id}/payments")
def recurring_payment_history(item_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(RecurringExpense).filter(
        RecurringExpense.id==item_id,
        RecurringExpense.family_id==user.family_id
    ).first()
    if not row: raise HTTPException(404,"Recurring expense not found")
    pays=db.query(RecurringPayment).filter(
        RecurringPayment.family_id==user.family_id,
        RecurringPayment.recurring_expense_id==item_id
    ).order_by(RecurringPayment.month.desc(),RecurringPayment.id.desc()).all()
    return [{"id":p.id,"month":p.month,"paid_date":p.paid_date,"paid_amount":p.paid_amount,"status":p.status,"source":p.source} for p in pays]

@app.delete("/recurring-expenses/{item_id}")
def delete_recurring(item_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(RecurringExpense).filter(RecurringExpense.id==item_id,RecurringExpense.family_id==user.family_id).first()
    if not row: raise HTTPException(404,"Recurring expense not found")
    if row.user_id != user.id: raise HTTPException(403,"You can delete only your own recurring expense")
    db.delete(row);db.commit();return {"message":"Recurring expense deleted"}

@app.get("/cash-flow")
def cash_flow(user:User=Depends(current_user),db:Session=Depends(get_db)):
    today=date.today(); start=today.replace(day=1); month=today.strftime("%Y-%m")
    exp_filter=visible_expense_filter(user)
    expenses=float(db.query(func.coalesce(func.sum(Expense.amount),0)).filter(
        Expense.family_id==user.family_id,exp_filter,Expense.expense_date>=start,Expense.expense_date<=today).scalar() or 0)

    iq=db.query(func.coalesce(func.sum(Income.amount),0)).filter(
        Income.family_id==user.family_id,Income.income_date>=start,Income.income_date<=today)
    if user.is_admin: iq=iq.filter(or_(Income.visibility=="family",Income.visibility=="admin",Income.user_id==user.id))
    else: iq=iq.filter(or_(Income.visibility=="family",Income.user_id==user.id))
    income=float(iq.scalar() or 0)

    rq=db.query(RecurringExpense).filter(RecurringExpense.family_id==user.family_id,RecurringExpense.is_active==True)
    if user.is_admin: rq=rq.filter(or_(RecurringExpense.visibility=="family",RecurringExpense.visibility=="admin",RecurringExpense.user_id==user.id))
    else: rq=rq.filter(or_(RecurringExpense.visibility=="family",RecurringExpense.user_id==user.id))
    recurring=rq.all()

    monthly_commitments=sum(float(r.amount) for r in recurring if r.frequency=="monthly")
    paid_ids=set(x[0] for x in db.query(RecurringPayment.recurring_expense_id).filter(
        RecurringPayment.family_id==user.family_id,
        RecurringPayment.month==month,
        RecurringPayment.status=="paid"
    ).all())

    pending_recurring=sum(float(r.amount) for r in recurring if r.frequency=="monthly" and r.id not in paid_ids)

    cq=db.query(CreditCardAccount).filter(CreditCardAccount.family_id==user.family_id,CreditCardAccount.is_active==True)
    if user.is_admin: cq=cq.filter(or_(CreditCardAccount.visibility=="family",CreditCardAccount.visibility=="admin",CreditCardAccount.user_id==user.id))
    else: cq=cq.filter(or_(CreditCardAccount.visibility=="family",CreditCardAccount.user_id==user.id))
    card_rows=cq.all()
    card_planned_commitments=sum(_planned_card_payment(r) for r in card_rows)
    pending_commitments=pending_recurring+card_planned_commitments

    upcoming=[]
    for r in recurring:
        if r.frequency!="monthly" or r.id in paid_ids: continue
        upcoming.append({
            "id":r.id,
            "title":r.title,
            "amount":float(r.amount),
            "due_day":r.due_day,
            "category":r.category.name,
            "status":"overdue" if today.day>r.due_day else "pending"
        })
    upcoming=sorted(upcoming,key=lambda x:x["due_day"])[:8]

    net=income-expenses
    free_cash_after_commitments=net-pending_commitments
    savings_rate=round(net/income*100,1) if income>0 else 0
    planned_savings_rate=round(free_cash_after_commitments/income*100,1) if income>0 else 0

    return {
        "income":income,
        "expenses":expenses,
        "net_cash_flow":net,
        "monthly_commitments":monthly_commitments,
        "pending_commitments":pending_commitments,
        "pending_recurring_commitments":pending_recurring,
        "planned_card_payments":card_planned_commitments,
        "free_cash_after_commitments":free_cash_after_commitments,
        "savings_rate":savings_rate,
        "planned_savings_rate":planned_savings_rate,
        "upcoming_commitments":upcoming
    }




def _merchant_fingerprint(description:str):
    s=str(description or "").lower()
    # remove UPI/reference-like IDs, dates, phone/account numbers and punctuation
    s=re.sub(r"https?://\S+"," ",s)
    s=re.sub(r"\b[a-z0-9._%+-]+@[a-z0-9.-]+\b"," ",s)
    s=re.sub(r"\b\d{3,}\b"," ",s)
    s=re.sub(r"[^a-z]+"," ",s)
    noise={
        "upi","payment","paid","pay","txn","transaction","debit","credit","transfer",
        "imps","neft","rtgs","bank","ref","reference","to","from","via","dr","cr",
        "purchase","pos","online","mobile","collect","sent","received"
    }
    tokens=[x for x in s.split() if len(x)>=2 and x not in noise]
    if not tokens:
        tokens=[x for x in re.sub(r"[^a-z]+"," ",str(description or "").lower()).split() if len(x)>=2]
    # first stable merchant words are enough to group repeated UPI descriptions
    return " ".join(tokens[:6]).strip()

def _similar_statement_rows(seed:StatementTransaction,db:Session,same_amount_only:bool=True):
    fp=_merchant_fingerprint(seed.description)
    if not fp:
        return [seed]
    q=db.query(StatementTransaction).filter(
        StatementTransaction.family_id==seed.family_id,
        StatementTransaction.account_id==seed.account_id,
        StatementTransaction.status=="unmatched"
    )
    if float(seed.debit or 0)>0:
        q=q.filter(StatementTransaction.debit>0)
        if same_amount_only:
            q=q.filter(StatementTransaction.debit>=float(seed.debit)-0.01,
                       StatementTransaction.debit<=float(seed.debit)+0.01)
    else:
        q=q.filter(StatementTransaction.credit>0)
        if same_amount_only:
            q=q.filter(StatementTransaction.credit>=float(seed.credit)-0.01,
                       StatementTransaction.credit<=float(seed.credit)+0.01)
    candidates=q.all()
    return [x for x in candidates if _merchant_fingerprint(x.description)==fp]

def _get_financial_account(account_id:int,user:User,db:Session,write:bool=False):
    q=db.query(FinancialAccount).filter(
        FinancialAccount.id==account_id,
        FinancialAccount.family_id==user.family_id
    )
    row=q.first()
    if not row:
        raise HTTPException(404,"Account not found")
    if write and not (user.is_admin or row.user_id==user.id):
        raise HTTPException(403,"You can manage only your own account")
    return row

@app.get("/financial-accounts")
def list_financial_accounts(user:User=Depends(current_user),db:Session=Depends(get_db)):
    q=db.query(FinancialAccount).filter(FinancialAccount.family_id==user.family_id)
    if not user.is_admin:
        q=q.filter(FinancialAccount.user_id==user.id)
    rows=q.order_by(FinancialAccount.is_active.desc(),FinancialAccount.account_name).all()
    return [{
        "id":r.id,"account_name":r.account_name,"institution":r.institution,
        "account_type":r.account_type,"last4":r.last4,"opening_balance":r.opening_balance,
        "is_active":r.is_active,"member_id":r.user_id,"member":r.user.name
    } for r in rows]

@app.post("/financial-accounts")
def add_financial_account(payload:FinancialAccountCreate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    owner_id=int(payload.user_id or user.id)
    if owner_id!=user.id and not user.is_admin:
        raise HTTPException(403,"Only family admin can add an account for another member")
    owner=db.query(User).filter(User.id==owner_id,User.family_id==user.family_id).first()
    if not owner:
        raise HTTPException(404,"Account owner not found")
    row=FinancialAccount(
        family_id=user.family_id,user_id=owner_id,
        account_name=payload.account_name.strip(),institution=payload.institution.strip(),
        account_type=payload.account_type,last4=payload.last4.strip()[-4:],
        opening_balance=payload.opening_balance,is_active=True
    )
    db.add(row);db.commit();db.refresh(row)
    return {"id":row.id,"message":"Financial account added"}

@app.put("/financial-accounts/{account_id}")
def edit_financial_account(account_id:int,payload:FinancialAccountCreate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=_get_financial_account(account_id,user,db,write=True)
    owner_id=int(payload.user_id or row.user_id)
    if owner_id!=row.user_id:
        if not user.is_admin:
            raise HTTPException(403,"Only family admin can change account owner")
        owner=db.query(User).filter(User.id==owner_id,User.family_id==user.family_id).first()
        if not owner:
            raise HTTPException(404,"Account owner not found")
        row.user_id=owner_id
    row.account_name=payload.account_name.strip()
    row.institution=payload.institution.strip()
    row.account_type=payload.account_type
    row.last4=payload.last4.strip()[-4:]
    row.opening_balance=payload.opening_balance
    db.commit()
    return {"message":"Financial account updated"}

@app.delete("/financial-accounts/{account_id}")
def deactivate_financial_account(account_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=_get_financial_account(account_id,user,db,write=True)
    row.is_active=False
    db.commit()
    return {"message":"Account deactivated; imported history retained"}

def _auto_match_statement_transaction(tx:StatementTransaction,account:FinancialAccount,db:Session):
    amount=float(tx.debit or tx.credit or 0)
    if amount<=0:
        return
    start=tx.txn_date-timedelta(days=2);end=tx.txn_date+timedelta(days=2)
    if tx.debit>0:
        q=db.query(Expense).filter(
            Expense.family_id==tx.family_id,
            Expense.user_id==account.user_id,
            Expense.expense_date>=start,Expense.expense_date<=end,
            Expense.amount>=amount-0.01,Expense.amount<=amount+0.01
        ).order_by(func.abs(func.julianday(Expense.expense_date)-func.julianday(tx.txn_date)))
        e=q.first()
        if e:
            tx.status="matched_expense";tx.matched_expense_id=e.id
    elif tx.credit>0:
        already_linked_ids=[
            x[0] for x in db.query(StatementTransaction.matched_income_id).filter(
                StatementTransaction.family_id==tx.family_id,
                StatementTransaction.matched_income_id.isnot(None)
            ).all()
        ]
        q=db.query(Income).filter(
            Income.family_id==tx.family_id,
            Income.user_id==account.user_id,
            Income.income_date>=start,Income.income_date<=end,
            Income.amount>=amount-0.01,Income.amount<=amount+0.01
        )
        if already_linked_ids:
            q=q.filter(~Income.id.in_(already_linked_ids))
        inc=q.order_by(func.abs(func.julianday(Income.income_date)-func.julianday(tx.txn_date))).first()
        if inc:
            tx.status="matched_income";tx.matched_income_id=inc.id

def _match_internal_transfers(family_id:int,db:Session):
    pending=db.query(StatementTransaction).filter(
        StatementTransaction.family_id==family_id,
        StatementTransaction.status=="unmatched"
    ).order_by(StatementTransaction.txn_date).all()
    debits=[x for x in pending if float(x.debit or 0)>0]
    credits=[x for x in pending if float(x.credit or 0)>0]
    used=set()
    for d in debits:
        if d.id in used: continue
        for c in credits:
            if c.id in used or c.account_id==d.account_id: continue
            if abs((c.txn_date-d.txn_date).days)>2: continue
            if abs(float(d.debit)-float(c.credit))>0.01: continue
            d.status="transfer_candidate";c.status="transfer_candidate"
            d.counterparty_account_id=c.account_id
            c.counterparty_account_id=d.account_id
            used.add(d.id);used.add(c.id)
            break

@app.post("/financial-accounts/{account_id}/statement-import")
async def import_statement(account_id:int,file:UploadFile=File(...),user:User=Depends(current_user),db:Session=Depends(get_db)):
    account=_get_financial_account(account_id,user,db,write=True)
    filename=file.filename or "statement"
    lower=filename.lower()
    if not lower.endswith((".csv",".txt",".xlsx",".xls",".pdf")):
        raise HTTPException(400,"Supported statement formats: CSV, XLS, XLSX and text-based PDF")
    content=await file.read()
    if not content:
        raise HTTPException(400,"Uploaded statement is empty")
    headers,raw_rows=_statement_rows(filename,content)
    records=_normalize_statement_records(headers,raw_rows)
    if not records:
        raise HTTPException(400,"No transaction rows could be read from the statement")

    batch=StatementImportBatch(
        family_id=user.family_id,account_id=account.id,uploaded_by_user_id=user.id,
        file_name=filename,row_count=len(records),status="processing"
    )
    db.add(batch);db.flush()

    imported=0;duplicates=0;matched=0
    for r in records:
        material=f"{account.id}|{r['txn_date'].isoformat()}|{r['description'].strip().lower()}|{r['reference'].strip().lower()}|{r['debit']:.2f}|{r['credit']:.2f}|{r['balance']}"
        key=hashlib.sha256(material.encode("utf-8")).hexdigest()
        exists=db.query(StatementTransaction).filter(StatementTransaction.dedupe_key==key).first()
        if exists:
            duplicates+=1
            continue
        tx=StatementTransaction(
            family_id=user.family_id,account_id=account.id,import_batch_id=batch.id,
            txn_date=r["txn_date"],description=r["description"],reference=r["reference"],
            debit=r["debit"],credit=r["credit"],balance=r["balance"],dedupe_key=key,status="unmatched"
        )
        db.add(tx);db.flush()
        _auto_match_statement_transaction(tx,account,db)
        if tx.status.startswith("matched_"):
            matched+=1
        imported+=1

    db.flush()
    _match_internal_transfers(user.family_id,db)
    batch.imported_count=imported;batch.duplicate_count=duplicates;batch.matched_count=matched;batch.status="completed"
    db.commit();db.refresh(batch)
    return {
        "batch_id":batch.id,"file_name":filename,"rows_detected":len(records),
        "imported":imported,"duplicates":duplicates,"matched_existing":matched,
        "message":"Statement imported. Review unmatched transactions before creating expenses or income."
    }

@app.get("/statement-imports")
def list_statement_imports(account_id:int|None=None,user:User=Depends(current_user),db:Session=Depends(get_db)):
    q=db.query(StatementImportBatch).filter(StatementImportBatch.family_id==user.family_id)
    if account_id is not None:
        account=_get_financial_account(account_id,user,db,write=False)
        if not user.is_admin and account.user_id!=user.id:
            raise HTTPException(403,"Account not accessible")
        q=q.filter(StatementImportBatch.account_id==account_id)
    elif not user.is_admin:
        ids=[x.id for x in db.query(FinancialAccount).filter(
            FinancialAccount.family_id==user.family_id,FinancialAccount.user_id==user.id).all()]
        q=q.filter(StatementImportBatch.account_id.in_(ids or [-1]))
    rows=q.order_by(StatementImportBatch.id.desc()).limit(100).all()
    return [{
        "id":r.id,"account_id":r.account_id,"account_name":r.account.account_name,
        "file_name":r.file_name,"row_count":r.row_count,"imported_count":r.imported_count,
        "duplicate_count":r.duplicate_count,"matched_count":r.matched_count,
        "status":r.status,"created_at":r.created_at
    } for r in rows]

@app.get("/statement-transactions")
def list_statement_transactions(
    account_id:int|None=None,status:str|None=None,flow:str|None=None,
    min_amount:float|None=Query(default=None,ge=0),
    max_amount:float|None=Query(default=None,ge=0),
    limit:int=Query(default=500,ge=1,le=2000),
    user:User=Depends(current_user),db:Session=Depends(get_db)
):
    q=db.query(StatementTransaction).filter(StatementTransaction.family_id==user.family_id)
    if account_id is not None:
        account=_get_financial_account(account_id,user,db,write=False)
        if not user.is_admin and account.user_id!=user.id:
            raise HTTPException(403,"Account not accessible")
        q=q.filter(StatementTransaction.account_id==account_id)
    elif not user.is_admin:
        ids=[x.id for x in db.query(FinancialAccount).filter(
            FinancialAccount.family_id==user.family_id,FinancialAccount.user_id==user.id).all()]
        q=q.filter(StatementTransaction.account_id.in_(ids or [-1]))
    if status:
        q=q.filter(StatementTransaction.status==status)
    if flow=="debit":
        q=q.filter(StatementTransaction.debit>0)
    elif flow=="credit":
        q=q.filter(StatementTransaction.credit>0)
    elif flow not in (None,"","all"):
        raise HTTPException(400,"flow must be debit, credit or all")

    # Amount filters apply to the actual transaction amount regardless of direction.
    if min_amount is not None:
        q=q.filter(or_(StatementTransaction.debit>=min_amount,StatementTransaction.credit>=min_amount))
    if max_amount is not None:
        q=q.filter(or_(
            and_(StatementTransaction.debit>0,StatementTransaction.debit<=max_amount),
            and_(StatementTransaction.credit>0,StatementTransaction.credit<=max_amount)
        ))
    rows=q.order_by(StatementTransaction.txn_date.desc(),StatementTransaction.id.desc()).limit(limit).all()
    account_ids={r.account_id for r in rows}|{r.counterparty_account_id for r in rows if r.counterparty_account_id}
    accounts={a.id:a for a in db.query(FinancialAccount).filter(FinancialAccount.id.in_(account_ids or [-1])).all()}
    return [{
        "id":r.id,"account_id":r.account_id,"account_name":accounts.get(r.account_id).account_name if accounts.get(r.account_id) else "",
        "txn_date":r.txn_date,"description":r.description,"reference":r.reference,
        "debit":r.debit,"credit":r.credit,"balance":r.balance,"status":r.status,
        "matched_expense_id":r.matched_expense_id,"matched_income_id":r.matched_income_id,
        "counterparty_account_id":r.counterparty_account_id,
        "counterparty_account":accounts.get(r.counterparty_account_id).account_name if r.counterparty_account_id and accounts.get(r.counterparty_account_id) else ""
    } for r in rows]

@app.post("/statement-transactions/{transaction_id}/create-expense")
def statement_create_expense(transaction_id:int,payload:StatementExpenseConfirm,user:User=Depends(current_user),db:Session=Depends(get_db)):
    seed=db.query(StatementTransaction).filter(
        StatementTransaction.id==transaction_id,StatementTransaction.family_id==user.family_id).first()
    if not seed: raise HTTPException(404,"Statement transaction not found")
    account=_get_financial_account(seed.account_id,user,db,write=True)
    if seed.status!="unmatched": raise HTTPException(409,f"Transaction is already {seed.status}")
    if float(seed.debit or 0)<=0: raise HTTPException(400,"Only debit transactions can create expenses")
    cat=db.query(Category).filter(Category.id==payload.category_id,Category.family_id==user.family_id).first()
    if not cat: raise HTTPException(404,"Category not found")

    rows=_similar_statement_rows(seed,db,payload.same_amount_only) if payload.apply_similar else [seed]
    created=[]
    for tx in rows:
        if tx.status!="unmatched" or float(tx.debit or 0)<=0: continue
        exp=Expense(
            family_id=user.family_id,user_id=account.user_id,category_id=payload.category_id,
            amount=float(tx.debit),expense_date=tx.txn_date,
            payment_mode=payload.payment_mode or f"{account.institution or account.account_name}",
            note=payload.note.strip() or tx.description,visibility="family",source="bank_statement"
        )
        db.add(exp);db.flush()
        tx.status="created_expense";tx.matched_expense_id=exp.id
        created.append(exp.id)
    db.commit()
    return {
        "message":"Expense created from statement" if len(created)==1 else f"{len(created)} similar expenses created",
        "expense_id":created[0] if created else None,
        "created_count":len(created),
        "merchant_fingerprint":_merchant_fingerprint(seed.description)
    }


@app.get("/statement-transactions/{transaction_id}/income-match-candidates")
def statement_income_match_candidates(
    transaction_id:int,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    tx=db.query(StatementTransaction).filter(
        StatementTransaction.id==transaction_id,
        StatementTransaction.family_id==user.family_id
    ).first()
    if not tx: raise HTTPException(404,"Statement transaction not found")
    account=_get_financial_account(tx.account_id,user,db,write=False)
    if float(tx.credit or 0)<=0: return []
    start=tx.txn_date-timedelta(days=7); end=tx.txn_date+timedelta(days=7)
    q=db.query(Income).filter(
        Income.family_id==user.family_id,
        Income.user_id==account.user_id,
        Income.income_date>=start,Income.income_date<=end,
        Income.amount>=float(tx.credit)*0.98,
        Income.amount<=float(tx.credit)*1.02
    )
    rows=q.order_by(func.abs(Income.amount-float(tx.credit)),func.abs(func.julianday(Income.income_date)-func.julianday(tx.txn_date))).limit(10).all()
    return [{
        "id":r.id,"amount":r.amount,"income_date":r.income_date,
        "source_name":r.source_name,"income_type":r.income_type,
        "member":r.user.name,
        "exact_amount":abs(float(r.amount)-float(tx.credit))<0.01,
        "days_apart":abs((r.income_date-tx.txn_date).days)
    } for r in rows]

@app.post("/statement-transactions/{transaction_id}/match-income/{income_id}")
def statement_match_existing_income(
    transaction_id:int,income_id:int,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    tx=db.query(StatementTransaction).filter(
        StatementTransaction.id==transaction_id,
        StatementTransaction.family_id==user.family_id
    ).first()
    if not tx: raise HTTPException(404,"Statement transaction not found")
    account=_get_financial_account(tx.account_id,user,db,write=True)
    if tx.status!="unmatched": raise HTTPException(409,f"Transaction is already {tx.status}")
    if float(tx.credit or 0)<=0: raise HTTPException(400,"Only credit transactions can match income")
    inc=db.query(Income).filter(
        Income.id==income_id,Income.family_id==user.family_id
    ).first()
    if not inc: raise HTTPException(404,"Income not found")
    if inc.user_id!=account.user_id and not user.is_admin:
        raise HTTPException(403,"Income belongs to another member")
    already=db.query(StatementTransaction).filter(
        StatementTransaction.family_id==user.family_id,
        StatementTransaction.matched_income_id==inc.id,
        StatementTransaction.status.in_(["matched_income","created_income"]),
        StatementTransaction.id!=tx.id
    ).first()
    if already: raise HTTPException(409,"That income is already matched to another bank credit")
    tx.status="matched_income"
    tx.matched_income_id=inc.id
    db.commit()
    return {"message":"Bank credit matched to existing income","income_id":inc.id}

@app.post("/statement-transactions/{transaction_id}/create-income")
def statement_create_income(transaction_id:int,payload:StatementIncomeConfirm,user:User=Depends(current_user),db:Session=Depends(get_db)):
    seed=db.query(StatementTransaction).filter(
        StatementTransaction.id==transaction_id,StatementTransaction.family_id==user.family_id).first()
    if not seed: raise HTTPException(404,"Statement transaction not found")
    account=_get_financial_account(seed.account_id,user,db,write=True)
    if seed.status!="unmatched": raise HTTPException(409,f"Transaction is already {seed.status}")
    if float(seed.credit or 0)<=0: raise HTTPException(400,"Only credit transactions can create income")

    rows=_similar_statement_rows(seed,db,payload.same_amount_only) if payload.apply_similar else [seed]
    created=[]
    for tx in rows:
        if tx.status!="unmatched" or float(tx.credit or 0)<=0: continue
        inc=Income(
            family_id=user.family_id,user_id=account.user_id,amount=float(tx.credit),
            income_date=tx.txn_date,source_name=payload.source_name or tx.description,
            income_type=payload.income_type,payment_mode=account.institution or account.account_name,
            note=payload.note.strip() or tx.description,visibility="family"
        )
        db.add(inc);db.flush()
        tx.status="created_income";tx.matched_income_id=inc.id
        created.append(inc.id)
    db.commit()
    return {
        "message":"Income created from statement" if len(created)==1 else f"{len(created)} similar income entries created",
        "income_id":created[0] if created else None,
        "created_count":len(created),
        "merchant_fingerprint":_merchant_fingerprint(seed.description)
    }

@app.post("/statement-transactions/{transaction_id}/ignore")
def ignore_statement_transaction(transaction_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    tx=db.query(StatementTransaction).filter(
        StatementTransaction.id==transaction_id,StatementTransaction.family_id==user.family_id).first()
    if not tx: raise HTTPException(404,"Statement transaction not found")
    _get_financial_account(tx.account_id,user,db,write=True)
    if tx.status not in {"unmatched","transfer_candidate"}: raise HTTPException(409,f"Transaction is already {tx.status}")
    tx.status="ignored";tx.counterparty_account_id=None;db.commit()
    return {"message":"Transaction ignored"}

@app.post("/statement-transactions/{transaction_id}/mark-transfer")
def mark_statement_transfer(transaction_id:int,counterparty_account_id:int|None=None,user:User=Depends(current_user),db:Session=Depends(get_db)):
    tx=db.query(StatementTransaction).filter(
        StatementTransaction.id==transaction_id,StatementTransaction.family_id==user.family_id).first()
    if not tx: raise HTTPException(404,"Statement transaction not found")
    _get_financial_account(tx.account_id,user,db,write=True)
    if tx.status not in {"unmatched","transfer_candidate"}:
        raise HTTPException(409,f"Transaction is already {tx.status}")
    if counterparty_account_id:
        counter=_get_financial_account(counterparty_account_id,user,db,write=False)
        if counter.id==tx.account_id: raise HTTPException(400,"Counterparty account must be different")
        tx.counterparty_account_id=counter.id
    tx.status="transfer";db.commit()
    return {"message":"Transaction marked as internal transfer"}


@app.post("/statement-transactions/bulk-ignore")
def bulk_ignore_statement_transactions(
    account_id:int,
    max_amount:float=Query(gt=0),
    flow:str="all",
    user:User=Depends(current_user),db:Session=Depends(get_db)
):
    account=_get_financial_account(account_id,user,db,write=True)
    q=db.query(StatementTransaction).filter(
        StatementTransaction.family_id==user.family_id,
        StatementTransaction.account_id==account.id,
        StatementTransaction.status=="unmatched"
    )
    if flow=="debit":
        q=q.filter(StatementTransaction.debit>0,StatementTransaction.debit<=max_amount)
    elif flow=="credit":
        q=q.filter(StatementTransaction.credit>0,StatementTransaction.credit<=max_amount)
    elif flow=="all":
        q=q.filter(or_(
            and_(StatementTransaction.debit>0,StatementTransaction.debit<=max_amount),
            and_(StatementTransaction.credit>0,StatementTransaction.credit<=max_amount)
        ))
    else:
        raise HTTPException(400,"flow must be debit, credit or all")
    rows=q.all()
    for tx in rows:
        tx.status="ignored"
        tx.counterparty_account_id=None
    db.commit()
    return {"ignored_count":len(rows),"max_amount":max_amount,"flow":flow}

@app.post("/statement-transactions/{transaction_id}/loan-received")
def statement_loan_received(
    transaction_id:int,
    payload:StatementLoanConfirm,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    seed=db.query(StatementTransaction).filter(
        StatementTransaction.id==transaction_id,
        StatementTransaction.family_id==user.family_id
    ).first()
    if not seed: raise HTTPException(404,"Statement transaction not found")
    account=_get_financial_account(seed.account_id,user,db,write=True)
    if seed.status!="unmatched": raise HTTPException(409,f"Transaction is already {seed.status}")
    if float(seed.credit or 0)<=0: raise HTTPException(400,"Loan received can only classify a bank credit")

    rows=_similar_statement_rows(seed,db,payload.same_amount_only) if payload.apply_similar else [seed]
    rows=[x for x in rows if x.status=="unmatched" and float(x.credit or 0)>0]
    total=sum(float(x.credit or 0) for x in rows)
    if total<=0: raise HTTPException(400,"No eligible bank credits found")

    loan=None
    if payload.loan_id is not None:
        loan=db.query(LoanAccount).filter(
            LoanAccount.id==payload.loan_id,
            LoanAccount.family_id==user.family_id,
            LoanAccount.is_active==True
        ).first()
        if not loan: raise HTTPException(404,"Loan not found")
        if not user.is_admin and loan.user_id!=user.id:
            raise HTTPException(403,"Loan not accessible")
        loan.outstanding_principal=float(loan.outstanding_principal or 0)+total
    else:
        loan=LoanAccount(
            family_id=user.family_id,
            user_id=account.user_id,
            loan_name=(payload.loan_name or "Bank loan").strip(),
            lender=(payload.lender or "").strip(),
            loan_type=payload.loan_type or "Other",
            outstanding_principal=total,
            emi_amount=0,
            interest_rate=0,
            remaining_months=0,
            emi_day=1,
            visibility="family",
            is_active=True
        )
        db.add(loan)
        db.flush()

    for tx in rows:
        tx.status="loan_received"
        # A loan credit is a liability movement, never recognized income.
        tx.matched_income_id=None
        tx.matched_expense_id=None

    db.commit()
    return {
        "message":"Loan credit classified",
        "loan_id":loan.id,
        "loan_name":loan.loan_name,
        "classified_count":len(rows),
        "loan_amount":total,
        "recognized_income_added":0
    }

@app.get("/statement-reconciliation-summary")
def statement_reconciliation_summary(account_id:int|None=None,user:User=Depends(current_user),db:Session=Depends(get_db)):
    q=db.query(StatementTransaction).filter(StatementTransaction.family_id==user.family_id)
    if account_id is not None:
        account=_get_financial_account(account_id,user,db,write=False)
        if not user.is_admin and account.user_id!=user.id: raise HTTPException(403,"Account not accessible")
        q=q.filter(StatementTransaction.account_id==account_id)
    elif not user.is_admin:
        ids=[x.id for x in db.query(FinancialAccount).filter(
            FinancialAccount.family_id==user.family_id,FinancialAccount.user_id==user.id).all()]
        q=q.filter(StatementTransaction.account_id.in_(ids or [-1]))
    rows=q.all()
    counts={}
    for r in rows:
        counts[r.status]=counts.get(r.status,0)+1
    return {
        "total":len(rows),"unmatched":counts.get("unmatched",0),
        "matched_existing":counts.get("matched_expense",0)+counts.get("matched_income",0),
        "created":counts.get("created_expense",0)+counts.get("created_income",0),
        "transfers":counts.get("transfer",0),"transfer_candidates":counts.get("transfer_candidate",0),
        "loans_received":counts.get("loan_received",0),"ignored":counts.get("ignored",0)
    }


@app.get("/goals")
def list_goals(user:User=Depends(current_user),db:Session=Depends(get_db)):
    q=db.query(SavingsGoal).filter(
        SavingsGoal.family_id==user.family_id,
        SavingsGoal.is_active==True
    )
    if not user.is_admin:
        q=q.filter(SavingsGoal.user_id==user.id)
    rows=q.order_by(SavingsGoal.priority,SavingsGoal.target_date,SavingsGoal.id).all()
    today=date.today()
    out=[]
    for g in rows:
        contributed=float(db.query(func.coalesce(func.sum(GoalContribution.amount),0)).filter(
            GoalContribution.family_id==user.family_id,
            GoalContribution.goal_id==g.id
        ).scalar() or 0)
        total_saved=float(g.current_saved or 0)+contributed
        month_start=date(today.year,today.month,1)
        saved_this_month=float(db.query(func.coalesce(func.sum(GoalContribution.amount),0)).filter(
            GoalContribution.family_id==user.family_id,
            GoalContribution.goal_id==g.id,
            GoalContribution.contribution_date>=month_start,
            GoalContribution.contribution_date<=today
        ).scalar() or 0)
        remaining=max(float(g.target_amount)-total_saved,0)
        months_left=None
        monthly_required=None
        if g.target_date:
            months_left=max((g.target_date.year-today.year)*12+(g.target_date.month-today.month),1)
            monthly_required=round(remaining/months_left,2) if remaining>0 else 0
        progress=round(total_saved/float(g.target_amount)*100,1) if g.target_amount else 0
        out.append({
            "id":g.id,"title":g.title,"goal_type":g.goal_type,
            "target_amount":float(g.target_amount),"opening_saved":float(g.current_saved or 0),
            "current_saved":total_saved,"saved_this_month":saved_this_month,
            "contribution_total":contributed,
            "remaining":remaining,"progress_pct":progress,
            "target_date":g.target_date,"months_left":months_left,
            "monthly_required":monthly_required,
            "priority":g.priority,"note":g.note,
            "member_id":g.user_id,"member":g.user.name
        })
    return out

@app.post("/goals")
def add_goal(payload:SavingsGoalCreate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    owner_id=int(payload.user_id or user.id)
    if owner_id!=user.id and not user.is_admin:
        raise HTTPException(403,"Only family admin can create a goal for another member")
    owner=db.query(User).filter(User.id==owner_id,User.family_id==user.family_id).first()
    if not owner:
        raise HTTPException(404,"Goal owner not found")
    row=SavingsGoal(
        family_id=user.family_id,user_id=owner_id,title=payload.title.strip(),
        goal_type=payload.goal_type,target_amount=payload.target_amount,
        current_saved=payload.current_saved,target_date=payload.target_date,
        priority=payload.priority,note=payload.note.strip(),is_active=True
    )
    db.add(row);db.commit();db.refresh(row)
    return {"id":row.id,"message":"Goal saved"}

@app.put("/goals/{goal_id}")
def edit_goal(goal_id:int,payload:SavingsGoalCreate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(SavingsGoal).filter(
        SavingsGoal.id==goal_id,SavingsGoal.family_id==user.family_id,SavingsGoal.is_active==True
    ).first()
    if not row: raise HTTPException(404,"Goal not found")
    if row.user_id!=user.id and not user.is_admin:
        raise HTTPException(403,"You can edit only your own goal")
    owner_id=int(payload.user_id or row.user_id)
    if owner_id!=row.user_id and not user.is_admin:
        raise HTTPException(403,"Only family admin can change goal owner")
    owner=db.query(User).filter(User.id==owner_id,User.family_id==user.family_id).first()
    if not owner: raise HTTPException(404,"Goal owner not found")
    row.user_id=owner_id
    row.title=payload.title.strip();row.goal_type=payload.goal_type
    row.target_amount=payload.target_amount;row.current_saved=payload.current_saved
    row.target_date=payload.target_date;row.priority=payload.priority;row.note=payload.note.strip()
    db.commit()
    return {"message":"Goal updated"}

@app.delete("/goals/{goal_id}")
def delete_goal(goal_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(SavingsGoal).filter(
        SavingsGoal.id==goal_id,SavingsGoal.family_id==user.family_id,SavingsGoal.is_active==True
    ).first()
    if not row: raise HTTPException(404,"Goal not found")
    if row.user_id!=user.id and not user.is_admin:
        raise HTTPException(403,"You can delete only your own goal")
    row.is_active=False;db.commit()
    return {"message":"Goal removed"}


@app.post("/goals/{goal_id}/contributions")
def add_goal_contribution(goal_id:int,payload:GoalContributionCreate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    goal=db.query(SavingsGoal).filter(
        SavingsGoal.id==goal_id,SavingsGoal.family_id==user.family_id,SavingsGoal.is_active==True
    ).first()
    if not goal: raise HTTPException(404,"Goal not found")
    if goal.user_id!=user.id and not user.is_admin:
        raise HTTPException(403,"You can contribute only to your own goal")
    row=GoalContribution(
        family_id=user.family_id,goal_id=goal.id,user_id=user.id,
        amount=payload.amount,contribution_date=payload.contribution_date,
        source=payload.source,note=payload.note.strip()
    )
    db.add(row);db.commit();db.refresh(row)
    return {"id":row.id,"message":"Goal saving recorded"}

@app.get("/goals/{goal_id}/contributions")
def list_goal_contributions(goal_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    goal=db.query(SavingsGoal).filter(
        SavingsGoal.id==goal_id,SavingsGoal.family_id==user.family_id,SavingsGoal.is_active==True
    ).first()
    if not goal: raise HTTPException(404,"Goal not found")
    if goal.user_id!=user.id and not user.is_admin:
        raise HTTPException(403,"Goal not accessible")
    rows=db.query(GoalContribution).filter(
        GoalContribution.family_id==user.family_id,GoalContribution.goal_id==goal.id
    ).order_by(GoalContribution.contribution_date.desc(),GoalContribution.id.desc()).all()
    return [{
        "id":r.id,"amount":r.amount,"contribution_date":r.contribution_date,
        "source":r.source,"note":r.note,"member":r.user.name
    } for r in rows]

@app.get("/goals-summary")
def goals_summary(user:User=Depends(current_user),db:Session=Depends(get_db)):
    rows=list_goals(user,db)
    target=sum(float(x["target_amount"]) for x in rows)
    saved=sum(float(x["current_saved"]) for x in rows)
    monthly=sum(float(x["monthly_required"] or 0) for x in rows)
    saved_this_month=sum(float(x.get("saved_this_month") or 0) for x in rows)
    on_track_count=sum(
        1 for x in rows
        if x.get("monthly_required") is None or float(x.get("saved_this_month") or 0)>=float(x.get("monthly_required") or 0)
    )
    return {
        "goal_count":len(rows),"target_total":target,"saved_total":saved,
        "remaining_total":max(target-saved,0),"monthly_required_total":monthly,
        "saved_this_month":saved_this_month,
        "on_track_count":on_track_count,
        "overall_progress_pct":round(saved/target*100,1) if target else 0
    }


def _month_bounds(month:str|None=None):
    if month is None:
        d=date.today()
        month=d.strftime("%Y-%m")
    try:
        year,mon=[int(x) for x in month.split("-")]
        start=date(year,mon,1)
    except Exception:
        raise HTTPException(400,"month must be YYYY-MM")
    last=calendar.monthrange(year,mon)[1]
    end=date(year,mon,last)
    return month,start,end

def _monthly_income_rows(user:User,db:Session,start:date,end:date):
    q=db.query(Income).filter(
        Income.family_id==user.family_id,
        Income.income_date>=start,Income.income_date<=end
    )
    if user.is_admin:
        q=q.filter(or_(Income.visibility=="family",Income.visibility=="admin",Income.user_id==user.id))
    else:
        q=q.filter(or_(Income.visibility=="family",Income.user_id==user.id))
    return q.all()

def _monthly_expense_rows(user:User,db:Session,start:date,end:date):
    return db.query(Expense).filter(
        Expense.family_id==user.family_id,
        visible_expense_filter(user),
        Expense.expense_date>=start,Expense.expense_date<=end
    ).all()

def monthly_financial_summary_data(month:str|None,user:User,db:Session):
    month,start,end=_month_bounds(month)
    today=date.today()
    effective_end=min(end,today) if start<=today<=end else end

    incomes=_monthly_income_rows(user,db,start,effective_end)
    expenses=_monthly_expense_rows(user,db,start,effective_end)
    income_total=sum(float(x.amount) for x in incomes)
    expense_total=sum(float(x.amount) for x in expenses)

    # Income by member/source.
    income_by_member={}
    income_by_source={}
    for x in incomes:
        name=x.user.name if x.user else "Member"
        income_by_member[name]=income_by_member.get(name,0.0)+float(x.amount)
        key=x.source_name or x.income_type or "Other"
        income_by_source[key]=income_by_source.get(key,0.0)+float(x.amount)

    # Expense by category/member.
    expense_by_category={}
    expense_by_member={}
    for x in expenses:
        cat=x.category.name if x.category else "Other"
        mem=x.user.name if x.user else "Member"
        expense_by_category[cat]=expense_by_category.get(cat,0.0)+float(x.amount)
        expense_by_member[mem]=expense_by_member.get(mem,0.0)+float(x.amount)

    # Approved family budget for the selected month.
    budget_row=db.query(Budget).filter(
        Budget.family_id==user.family_id,
        Budget.month==month,
        Budget.scope_type=="family"
    ).first()
    family_budget=float(budget_row.amount) if budget_row else 0.0

    # Commitments. For the active month, reserve only unpaid commitments from cash.
    recurring_q=db.query(RecurringExpense).filter(
        RecurringExpense.family_id==user.family_id,
        RecurringExpense.is_active==True,
        RecurringExpense.frequency=="monthly"
    )
    if user.is_admin:
        recurring_q=recurring_q.filter(or_(
            RecurringExpense.visibility=="family",RecurringExpense.visibility=="admin",RecurringExpense.user_id==user.id))
    else:
        recurring_q=recurring_q.filter(or_(RecurringExpense.visibility=="family",RecurringExpense.user_id==user.id))
    recurring_rows=recurring_q.all()
    recurring_plan=sum(float(x.amount) for x in recurring_rows)
    paid_recurring_ids=set(x[0] for x in db.query(RecurringPayment.recurring_expense_id).filter(
        RecurringPayment.family_id==user.family_id,
        RecurringPayment.month==month,
        RecurringPayment.status=="paid"
    ).all())
    pending_recurring=sum(float(x.amount) for x in recurring_rows if x.id not in paid_recurring_ids)

    # Use the existing cash-flow engine for the active month so every screen uses
    # the same commitment rules. Loan/bill items that are already mapped into
    # recurring commitments are therefore not counted a second time here.
    is_current=(month==today.strftime("%Y-%m"))
    card_plan=0.0
    loan_plan=0.0
    bill_plan=0.0
    if is_current:
        cf_current=cash_flow(user,db)
        pending_commitments=float(cf_current.get("pending_commitments") or 0)
        pending_recurring=float(cf_current.get("pending_recurring_commitments") or 0)
        card_plan=float(cf_current.get("planned_card_payments") or 0)
        total_commitment_plan=float(cf_current.get("monthly_commitments") or 0)+card_plan
    else:
        pending_commitments=0.0
        total_commitment_plan=recurring_plan

    # Goals: actual contribution in selected month + required monthly saving based on current goal position.
    goal_rows=list_goals(user,db)
    goal_required=sum(float(x.get("monthly_required") or 0) for x in goal_rows)
    goal_saved=float(db.query(func.coalesce(func.sum(GoalContribution.amount),0)).filter(
        GoalContribution.family_id==user.family_id,
        GoalContribution.contribution_date>=start,
        GoalContribution.contribution_date<=end
    ).scalar() or 0)
    goal_gap=max(goal_required-goal_saved,0.0)

    # True surplus is what remains after actual expenses, pending obligations and tax provision.
    # Goals are funded FROM surplus; a goal target is not a compulsory monthly expense.
    pre_tax_surplus=income_total-expense_total-pending_commitments

    report_fy=_financial_year_for(start)
    tax_profiles=db.query(TaxProfile).filter(
        TaxProfile.family_id==user.family_id,
        TaxProfile.financial_year==report_fy
    ).all()
    # Tax is intentionally simple in the core product: a user-configured percentage
    # of recognized monthly income. ITR preparation belongs to a separate market add-on.
    tax_reserve_total=0.0
    tax_breakdown=[]
    for tp in tax_profiles:
        pct=float(tp.tax_reserve_percent or 0)
        member_income=sum(float(x.amount) for x in incomes if x.user_id==tp.user_id)
        member_tax=member_income*pct/100.0
        tax_reserve_total+=member_tax
        member=db.get(User,tp.user_id)
        tax_breakdown.append({
            "member":member.name if member else "Member",
            "percent":pct,
            "income":member_income,
            "tax":member_tax
        })

    tax_reserve_applied=min(max(pre_tax_surplus,0.0),tax_reserve_total)
    true_surplus=max(pre_tax_surplus-tax_reserve_applied,0.0)
    shortfall=max(-(pre_tax_surplus-tax_reserve_applied),0.0)

    # Liquidity is retained after tax provision.
    liquidity_buffer=min(true_surplus,max(income_total*0.10,0.0)) if is_current else 0.0
    safe_before_plan=max(true_surplus-liquidity_buffer,0.0)
    goal_reserve=goal_required  # reference only

    # One authoritative money plan per month. Once approved, the plan itself reserves
    # the money. Execution only tells Nexus WHERE it went; it must not reserve it again.
    plan=db.query(SurplusAllocationPlan).filter(
        SurplusAllocationPlan.family_id==user.family_id,
        SurplusAllocationPlan.month==month,
        SurplusAllocationPlan.status.in_(["approved","adjusted"])
    ).order_by(SurplusAllocationPlan.id.desc()).first()

    plan_goal_total=float(plan.goals or 0) if plan else 0.0
    plan_investment_total=float(plan.investments or 0) if plan else 0.0
    plan_committed_total=plan_goal_total+plan_investment_total
    safe_to_allocate=max(safe_before_plan-plan_committed_total,0.0)

    # Execution status for the current authoritative plan. This affects display/progress,
    # not Safe to Allocate, because the plan already reserved the money.
    executed_rows=[]
    if plan is not None:
        executed_rows=db.query(InvestmentTransaction).filter(
            InvestmentTransaction.family_id==user.family_id,
            InvestmentTransaction.surplus_plan_id==plan.id,
            InvestmentTransaction.transaction_type=="contribution"
        ).all()
    executed_investments=sum(float(x.amount) for x in executed_rows if x.goal_id is None)
    executed_goals=sum(float(x.amount) for x in executed_rows if x.goal_id is not None)
    executed_total=executed_investments+executed_goals

    # Only suggest a new allocation when this month does not already have an approved plan.
    priority_weight={"high":3.0,"medium":2.0,"low":1.0}
    candidates=[]
    for g in goal_rows:
        rem=float(g.get("remaining") or 0)
        if rem<=0: continue
        monthly=float(g.get("monthly_required") or 0)
        weight=priority_weight.get(str(g.get("priority") or "medium").lower(),2.0)
        months=max(int(g.get("months_left") or 12),1)
        urgency=1.0+(1.0/min(months,24))
        candidates.append((g,weight*urgency,max(monthly,0.0),rem))

    remaining=safe_before_plan if plan is None else 0.0
    goal_allocations=[]
    total_required=sum(x[2] for x in candidates)
    if total_required>0 and remaining>0:
        ratio=min(1.0,remaining/total_required)
        for g,w,monthly,rem in candidates:
            amt=min(monthly*ratio,rem)
            if amt>0:
                goal_allocations.append({
                    "goal_id":g["id"],"title":g["title"],"member":g["member"],
                    "priority":g["priority"],"amount":round(amt,2)
                })
                remaining-=amt

    # Any extra surplus is split once between goal acceleration and investments.
    investment_floor=remaining*0.35 if remaining>0 else 0.0
    goal_acceleration=max(remaining-investment_floor,0.0)
    if goal_acceleration>0 and candidates:
        weight_total=sum(x[1] for x in candidates)
        for g,w,monthly,rem in candidates:
            already=sum(x["amount"] for x in goal_allocations if x["goal_id"]==g["id"])
            room=max(rem-already,0.0)
            extra=min(goal_acceleration*(w/weight_total),room)
            if extra<=0: continue
            existing=next((x for x in goal_allocations if x["goal_id"]==g["id"]),None)
            if existing: existing["amount"]=round(existing["amount"]+extra,2)
            else:
                goal_allocations.append({
                    "goal_id":g["id"],"title":g["title"],"member":g["member"],
                    "priority":g["priority"],"amount":round(extra,2)
                })
        allocated_goals=sum(x["amount"] for x in goal_allocations)
        remaining=max(safe_before_plan-allocated_goals,0.0)

    goal_alloc=sum(x["amount"] for x in goal_allocations)
    emergency_alloc=sum(
        x["amount"] for x in goal_allocations
        if any(g["id"]==x["goal_id"] and str(g.get("goal_type") or "").lower()=="emergency fund" for g in goal_rows)
    )
    investment_alloc=max(remaining,0.0)

    # Financial-year tax provision total using the same configured percentages.
    fy_year=int(report_fy.split("-")[0])
    fy_start=date(fy_year,4,1)
    fy_end=min(effective_end,date(fy_year+1,3,31))
    fy_income_rows=_monthly_income_rows(user,db,fy_start,fy_end)
    tax_fy_total=0.0
    for tp in tax_profiles:
        pct=float(tp.tax_reserve_percent or 0)
        member_fy_income=sum(float(x.amount) for x in fy_income_rows if x.user_id==tp.user_id)
        tax_fy_total+=member_fy_income*pct/100.0

    # Investment reporting: monthly movement + total portfolio.
    investment_month_rows=db.query(InvestmentTransaction).filter(
        InvestmentTransaction.family_id==user.family_id,
        InvestmentTransaction.transaction_type=="contribution",
        InvestmentTransaction.transaction_date>=start,
        InvestmentTransaction.transaction_date<=end
    ).all()
    investment_month_by_head={}
    for tx in investment_month_rows:
        head=tx.investment.asset_type if tx.investment else "Investment"
        simple_prefix=f"Simple allocation {month} | "
        if tx.note and tx.note.startswith(simple_prefix):
            head=tx.note[len(simple_prefix):]
        investment_month_by_head[head]=investment_month_by_head.get(head,0.0)+float(tx.amount or 0)
    investment_month_total=sum(investment_month_by_head.values())
    portfolio_rows=db.query(Investment).filter(
        Investment.family_id==user.family_id,
        Investment.is_active==True
    ).all()
    investment_portfolio_total=sum(float(x.current_value or 0) for x in portfolio_rows)

    # Previous-month comparison from recorded transactions.
    prev_anchor=start-timedelta(days=1)
    prev_month=prev_anchor.strftime("%Y-%m")
    _,prev_start,prev_end=_month_bounds(prev_month)
    prev_income=sum(float(x.amount) for x in _monthly_income_rows(user,db,prev_start,prev_end))
    prev_expenses=sum(float(x.amount) for x in _monthly_expense_rows(user,db,prev_start,prev_end))

    # Current intelligence is useful only for the active month.
    report_alerts=[]
    if is_current:
        try:
            report_alerts=list((intelligence(user,db).get("alerts") or []))[:5]
        except Exception:
            report_alerts=[]

    # Live current-month goal allocation from the authoritative money plan.
    # This is planning allocation, separate from actual GoalContribution payments.
    goal_plan_map={}
    if plan is not None:
        for line in db.query(SurplusGoalAllocation).filter(
            SurplusGoalAllocation.plan_id==plan.id
        ).all():
            goal_plan_map[line.goal_id]=float(line.amount or 0)
    for g in goal_rows:
        g["allocated_this_month"]=goal_plan_map.get(g["id"],0.0)
    goal_allocated_this_month=sum(goal_plan_map.values())

    return {
        "month":month,
        "period_start":start.isoformat(),
        "period_end":effective_end.isoformat(),
        "income":income_total,
        "expenses":expense_total,
        "net_after_expenses":income_total-expense_total,
        "family_budget":family_budget,
        "budget_remaining":family_budget-expense_total if family_budget>0 else 0.0,
        "budget_used_pct":round(expense_total/family_budget*100,1) if family_budget>0 else 0.0,
        "commitment_plan":total_commitment_plan,
        "pending_commitments":pending_commitments,
        "pending_recurring":pending_recurring if is_current else 0.0,
        "planned_card_payments":card_plan,
        "planned_loan_payments":loan_plan,
        "planned_bills":bill_plan,
        "free_cash_after_commitments":pre_tax_surplus,
        "pre_tax_surplus":pre_tax_surplus,
        "goal_required":goal_required,
        "goal_saved":goal_saved,
        "goal_allocated_this_month":goal_allocated_this_month,
        "goal_gap":goal_gap,
        "goal_reserve":goal_reserve,
        "goal_monthly_required":goal_required,
        "true_surplus":true_surplus,
        "shortfall":shortfall,
        "liquidity_buffer":liquidity_buffer,
        "tax_reserve":tax_reserve_applied,
        "tax_breakdown":tax_breakdown,
        "tax_fy_total":tax_fy_total,
        "tax_provision_configured":len(tax_profiles)>0,
        "safe_before_plan":safe_before_plan,
        "plan_goal_total":plan_goal_total,
        "plan_investment_total":plan_investment_total,
        "plan_committed_total":plan_committed_total,
        "executed_goal_allocations":executed_goals,
        "executed_investments":executed_investments,
        "executed_total":executed_total,
        "safe_to_allocate":safe_to_allocate,
        "investment_month_total":investment_month_total,
        "investment_month_by_head":[
            {"head":k,"amount":v}
            for k,v in sorted(investment_month_by_head.items(),key=lambda x:x[1],reverse=True)
        ],
        "investment_portfolio_total":investment_portfolio_total,
        "suggested_allocation":{
            # Liquidity and tax reserve are already protected ABOVE safe_to_allocate.
            # Only goal allocations + investments may consume safe_to_allocate.
            "protected_liquidity":round(liquidity_buffer,2),
            "protected_tax_reserve":round(tax_reserve_applied,2),
            "goals":round(goal_alloc,2),
            "investments":round(investment_alloc,2),
            "goal_allocations":goal_allocations,
            "allocation_total":round(goal_alloc+investment_alloc,2)
        },
        "approved_allocation":None if plan is None else {
            "status":plan.status,
            "goals":plan.goals,
            "investments":plan.investments,
            "executed_goals":executed_goals,
            "executed_investments":executed_investments,
            "executed_total":executed_total,
            "remaining_safe_to_allocate":safe_to_allocate,
            "note":plan.note,
            "goal_allocations":[{
                "goal_id":x.goal_id,
                "title":x.goal.title if x.goal else "Goal",
                "member":x.goal.user.name if x.goal and x.goal.user else "",
                "priority":x.goal.priority if x.goal else "",
                "amount":x.amount,
                "executed_amount":float(db.query(func.coalesce(func.sum(InvestmentTransaction.amount),0)).filter(
                    InvestmentTransaction.family_id==user.family_id,
                    InvestmentTransaction.surplus_plan_id==plan.id,
                    InvestmentTransaction.goal_id==x.goal_id,
                    InvestmentTransaction.transaction_type=="contribution"
                ).scalar() or 0)
            } for x in db.query(SurplusGoalAllocation).filter(
                SurplusGoalAllocation.plan_id==plan.id
            ).all()]
        },
        "previous_month":{
            "month":prev_month,
            "income":prev_income,
            "expenses":prev_expenses,
            "income_change_pct":round((income_total-prev_income)/prev_income*100,1) if prev_income>0 else None,
            "expense_change_pct":round((expense_total-prev_expenses)/prev_expenses*100,1) if prev_expenses>0 else None
        },
        "intelligence_alerts":report_alerts,
        "income_by_member":[{"member":k,"amount":v} for k,v in sorted(income_by_member.items(),key=lambda x:x[1],reverse=True)],
        "income_by_source":[{"source":k,"amount":v} for k,v in sorted(income_by_source.items(),key=lambda x:x[1],reverse=True)],
        "expense_by_category":[{"category":k,"amount":v} for k,v in sorted(expense_by_category.items(),key=lambda x:x[1],reverse=True)],
        "expense_by_member":[{"member":k,"amount":v} for k,v in sorted(expense_by_member.items(),key=lambda x:x[1],reverse=True)],
        "goals":goal_rows,
    }

@app.get("/monthly-financial-summary")
def monthly_financial_summary(
    month:str|None=None,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    return monthly_financial_summary_data(month,user,db)


def _current_money_plan(month:str,user:User,db:Session):
    return db.query(SurplusAllocationPlan).filter(
        SurplusAllocationPlan.family_id==user.family_id,
        SurplusAllocationPlan.month==month,
        SurplusAllocationPlan.status.in_(["approved","adjusted"])
    ).order_by(SurplusAllocationPlan.id.desc()).first()

def _ensure_money_plan(month:str,user:User,db:Session,safe_before:float):
    row=_current_money_plan(month,user,db)
    if row is None:
        row=SurplusAllocationPlan(
            family_id=user.family_id,month=month,safe_to_allocate=safe_before,
            cash_buffer=0,emergency_fund=0,goals=0,investments=0,
            status="adjusted",note="",created_by=user.id
        )
        db.add(row);db.flush()
    return row

@app.get("/simple-allocation-summary")
def simple_allocation_summary(
    month:str|None=None,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    month,start,end=_month_bounds(month)
    summary=monthly_financial_summary_data(month,user,db)
    plan=_current_money_plan(month,user,db)
    safe=float(summary.get("safe_before_plan") or 0)
    goal_lines=[]
    if plan is not None:
        goal_lines=[{
            "goal_id":x.goal_id,
            "title":x.goal.title if x.goal else "Goal",
            "member":x.goal.user.name if x.goal and x.goal.user else "",
            "amount":float(x.amount or 0)
        } for x in db.query(SurplusGoalAllocation).filter(
            SurplusGoalAllocation.plan_id==plan.id
        ).all()]

    simple_prefix=f"Simple allocation {month} | "
    simple_txs=[]
    if plan is not None:
        simple_txs=db.query(InvestmentTransaction).filter(
            InvestmentTransaction.family_id==user.family_id,
            InvestmentTransaction.surplus_plan_id==plan.id,
            InvestmentTransaction.transaction_type=="contribution",
            InvestmentTransaction.goal_id.is_(None),
            InvestmentTransaction.note.like(simple_prefix+"%")
        ).all()

    investment_rows=[{
        "head":x.note[len(simple_prefix):] if x.note.startswith(simple_prefix) else x.investment.asset_type,
        "amount":float(x.amount or 0),
        "investment_id":x.investment_id
    } for x in simple_txs]

    goal_total=float(plan.goals or 0) if plan else 0
    investment_total=float(plan.investments or 0) if plan else 0
    return {
        "month":month,
        "safe_before_plan":safe,
        "goal_total":goal_total,
        "investment_total":investment_total,
        "unallocated":max(safe-goal_total-investment_total,0),
        "available_for_goals":max(safe-investment_total,0),
        "available_for_investments":max(safe-goal_total,0),
        "goal_allocations":goal_lines,
        "investment_rows":investment_rows,
        "plan_id":None if plan is None else plan.id
    }

@app.post("/simple-goal-allocation")
def save_simple_goal_allocation(
    payload:SimpleGoalAllocationRequest,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    if not user.is_admin:
        raise HTTPException(403,"Only family admin can allocate family surplus")
    summary=monthly_financial_summary_data(payload.month,user,db)
    safe=float(summary.get("safe_before_plan") or 0)
    plan=_ensure_money_plan(payload.month,user,db,safe)
    investment_total=float(plan.investments or 0)

    seen=set(); goal_total=0.0
    valid={g["id"] for g in summary.get("goals",[])}
    for x in payload.allocations:
        if x.goal_id in seen: raise HTTPException(400,"Duplicate goal")
        seen.add(x.goal_id)
        if x.goal_id not in valid: raise HTTPException(400,"Invalid family goal")
        goal_total+=float(x.amount or 0)
    if goal_total+investment_total>safe+0.01:
        raise HTTPException(400,f"Allocation exceeds available surplus by {goal_total+investment_total-safe:.2f}")

    db.query(SurplusGoalAllocation).filter(
        SurplusGoalAllocation.plan_id==plan.id
    ).delete(synchronize_session=False)
    for x in payload.allocations:
        if x.amount<=0: continue
        db.add(SurplusGoalAllocation(
            family_id=user.family_id,plan_id=plan.id,
            goal_id=x.goal_id,amount=x.amount
        ))
    plan.goals=goal_total
    plan.safe_to_allocate=safe
    plan.status="adjusted"
    db.commit()
    return {
        "message":"Goal allocation saved",
        "goal_total":goal_total,
        "available_for_investments":max(safe-goal_total,0),
        "unallocated":max(safe-goal_total-investment_total,0)
    }

@app.post("/simple-investment-allocation")
def save_simple_investment_allocation(
    payload:SimpleInvestmentAllocationRequest,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    if not user.is_admin:
        raise HTTPException(403,"Only family admin can allocate family surplus")
    summary=monthly_financial_summary_data(payload.month,user,db)
    safe=float(summary.get("safe_before_plan") or 0)
    plan=_ensure_money_plan(payload.month,user,db,safe)
    goal_total=float(plan.goals or 0)

    cleaned=[]
    seen=set()
    for x in payload.rows:
        head=x.head.strip()
        if not head or x.amount<=0: continue
        key=head.lower()
        if key in seen: raise HTTPException(400,f"Duplicate investment head: {head}")
        seen.add(key)
        cleaned.append((head,float(x.amount)))
    investment_total=sum(x[1] for x in cleaned)
    if goal_total+investment_total>safe+0.01:
        raise HTTPException(400,f"Allocation exceeds available surplus by {goal_total+investment_total-safe:.2f}")

    prefix=f"Simple allocation {payload.month} | "
    existing=db.query(InvestmentTransaction).filter(
        InvestmentTransaction.family_id==user.family_id,
        InvestmentTransaction.surplus_plan_id==plan.id,
        InvestmentTransaction.transaction_type=="contribution",
        InvestmentTransaction.goal_id.is_(None),
        InvestmentTransaction.note.like(prefix+"%")
    ).all()
    by_head={}
    for tx in existing:
        head=tx.note[len(prefix):] if tx.note.startswith(prefix) else tx.investment.asset_type
        by_head[head.lower()]=tx

    desired={head.lower():(head,amt) for head,amt in cleaned}
    all_keys=set(by_head)|set(desired)
    today=date.today()

    for key in all_keys:
        tx=by_head.get(key)
        head,amount=desired.get(key,(None,0.0))
        old_amount=float(tx.amount or 0) if tx else 0.0
        delta=amount-old_amount

        if tx is None and amount>0:
            asset=head
            inv=db.query(Investment).filter(
                Investment.family_id==user.family_id,
                Investment.user_id==user.id,
                Investment.name==head,
                Investment.source=="simple_allocation",
                Investment.is_active==True
            ).first()
            if inv is None:
                risk="low" if head in {"Fixed Deposit","PPF / EPF","Bond"} else ("medium" if head in {"Mutual Fund","Gold"} else "medium")
                inv=Investment(
                    family_id=user.family_id,user_id=user.id,
                    asset_type=asset,name=head,
                    invested_amount=0,current_value=0,
                    contribution_type="lumpsum",monthly_contribution=0,
                    account_ref="",institution="",risk_level=risk,
                    investment_date=today,maturity_date=None,units=0,
                    status="active",source="simple_allocation",
                    note="Simple monthly allocation",visibility="family",is_active=True
                )
                db.add(inv);db.flush()
            tx=InvestmentTransaction(
                family_id=user.family_id,user_id=user.id,
                investment_id=inv.id,transaction_type="contribution",
                amount=amount,transaction_date=today,
                goal_id=None,surplus_plan_id=plan.id,
                note=prefix+head
            )
            db.add(tx)
            inv.invested_amount=float(inv.invested_amount or 0)+amount
            inv.current_value=float(inv.current_value or 0)+amount
        elif tx is not None:
            inv=tx.investment
            if abs(delta)>0.001:
                inv.invested_amount=max(float(inv.invested_amount or 0)+delta,0)
                inv.current_value=max(float(inv.current_value or 0)+delta,0)
            if amount<=0:
                db.delete(tx)
            else:
                tx.amount=amount
                tx.transaction_date=today
                tx.note=prefix+(head or tx.note[len(prefix):])

    plan.investments=investment_total
    plan.safe_to_allocate=safe
    plan.status="adjusted"
    db.commit()
    return {
        "message":"Investment allocation saved",
        "investment_total":investment_total,
        "unallocated":max(safe-goal_total-investment_total,0)
    }

@app.post("/surplus-allocation")
def confirm_surplus_allocation(
    payload:SurplusAllocationConfirm,
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    if not user.is_admin:
        raise HTTPException(403,"Only family admin can approve the family money plan")

    summary=monthly_financial_summary_data(payload.month,user,db)
    safe_before=float(summary.get("safe_before_plan") or 0)

    if payload.status not in {"approved","adjusted","skipped"}:
        raise HTTPException(400,"status must be approved, adjusted or skipped")

    goal_total=sum(float(x.amount or 0) for x in payload.goal_allocations)
    investment_total=float(payload.investments or 0)
    total=goal_total+investment_total

    if payload.status!="skipped" and total>safe_before+0.01:
        raise HTTPException(
            400,
            f"Plan {total:.2f} exceeds available surplus {safe_before:.2f}"
        )

    valid_goal_ids={g["id"] for g in summary.get("goals",[])}
    seen=set()
    for x in payload.goal_allocations:
        if x.goal_id in seen:
            raise HTTPException(400,"The same goal cannot appear twice")
        seen.add(x.goal_id)
        if x.goal_id not in valid_goal_ids:
            raise HTTPException(400,f"Goal {x.goal_id} is not an active family goal")

    # One authoritative row per month: edit the same plan instead of creating another
    # plan every time the user adjusts it.
    row=db.query(SurplusAllocationPlan).filter(
        SurplusAllocationPlan.family_id==user.family_id,
        SurplusAllocationPlan.month==payload.month,
        SurplusAllocationPlan.status.in_(["approved","adjusted"])
    ).order_by(SurplusAllocationPlan.id.desc()).first()

    if row is None:
        row=SurplusAllocationPlan(
            family_id=user.family_id,month=payload.month,
            created_by=user.id,cash_buffer=0,emergency_fund=0
        )
        db.add(row);db.flush()
    else:
        # Do not allow an edited plan to go below money already executed.
        executed_general=float(db.query(func.coalesce(func.sum(InvestmentTransaction.amount),0)).filter(
            InvestmentTransaction.family_id==user.family_id,
            InvestmentTransaction.surplus_plan_id==row.id,
            InvestmentTransaction.goal_id.is_(None),
            InvestmentTransaction.transaction_type=="contribution"
        ).scalar() or 0)
        if investment_total+0.01<executed_general:
            raise HTTPException(400,f"Investment plan cannot be below already invested amount {executed_general:.2f}")

        existing_goal_exec={}
        for tx in db.query(InvestmentTransaction).filter(
            InvestmentTransaction.family_id==user.family_id,
            InvestmentTransaction.surplus_plan_id==row.id,
            InvestmentTransaction.goal_id.is_not(None),
            InvestmentTransaction.transaction_type=="contribution"
        ).all():
            existing_goal_exec[tx.goal_id]=existing_goal_exec.get(tx.goal_id,0.0)+float(tx.amount)
        requested={x.goal_id:float(x.amount or 0) for x in payload.goal_allocations}
        for gid,used in existing_goal_exec.items():
            if requested.get(gid,0.0)+0.01<used:
                raise HTTPException(400,f"Goal allocation cannot be below already deployed amount {used:.2f}")

        db.query(SurplusGoalAllocation).filter(
            SurplusGoalAllocation.plan_id==row.id
        ).delete(synchronize_session=False)

    row.safe_to_allocate=safe_before
    row.goals=goal_total
    row.investments=investment_total
    row.status=payload.status
    row.note=payload.note.strip()

    if payload.status!="skipped":
        for x in payload.goal_allocations:
            if x.amount<=0: continue
            db.add(SurplusGoalAllocation(
                family_id=user.family_id,
                plan_id=row.id,
                goal_id=x.goal_id,
                amount=x.amount
            ))

    db.commit();db.refresh(row)
    return {
        "id":row.id,
        "message":"Monthly money plan saved",
        "available_surplus":safe_before,
        "allocated_total":total,
        "unallocated":max(safe_before-total,0)
    }

def _build_monthly_pdf(summary:dict,family_name:str,currency_code:str='INR'):
    from reportlab.lib import colors
    from reportlab.lib.pagesizes import A4
    from reportlab.lib.styles import getSampleStyleSheet, ParagraphStyle
    from reportlab.lib.units import mm
    from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, Table, TableStyle

    buffer=io.BytesIO()
    doc=SimpleDocTemplate(
        buffer,pagesize=A4,
        rightMargin=15*mm,leftMargin=15*mm,topMargin=14*mm,bottomMargin=14*mm
    )
    styles=getSampleStyleSheet()
    title=ParagraphStyle("t",parent=styles["Title"],fontName="Helvetica-Bold",
        fontSize=19,leading=22,textColor=colors.HexColor("#172033"))
    sub=ParagraphStyle("s",parent=styles["Normal"],fontSize=9,leading=12,
        textColor=colors.HexColor("#687386"))
    h=ParagraphStyle("h",parent=styles["Heading2"],fontName="Helvetica-Bold",
        fontSize=12,leading=15,textColor=colors.HexColor("#172033"),spaceBefore=8,spaceAfter=5)
    normal=ParagraphStyle("n",parent=styles["Normal"],fontSize=9,leading=12)

    currency_code=(currency_code or "INR").upper()
    currency_labels={
        "INR":"INR","USD":"USD","GBP":"GBP","EUR":"EUR","AED":"AED"
    }
    currency_label=currency_labels.get(currency_code,currency_code)

    def money(v):
        v=float(v or 0)
        return f"{'-' if v<0 else ''}{currency_label} {abs(v):,.0f}"

    def rows_table(rows):
        data=[[Paragraph(str(a),normal),Paragraph(str(b),ParagraphStyle(
            "v",parent=normal,fontName="Helvetica-Bold",alignment=2))] for a,b in rows]
        tab=Table(data,colWidths=[100*mm,64*mm],hAlign="LEFT")
        tab.setStyle(TableStyle([
            ("BACKGROUND",(0,0),(-1,-1),colors.HexColor("#F7F9FC")),
            ("BOX",(0,0),(-1,-1),0.35,colors.HexColor("#E2E7EF")),
            ("INNERGRID",(0,0),(-1,-1),0.2,colors.HexColor("#E6EBF2")),
            ("LEFTPADDING",(0,0),(-1,-1),7),("RIGHTPADDING",(0,0),(-1,-1),7),
            ("TOPPADDING",(0,0),(-1,-1),6),("BOTTOMPADDING",(0,0),(-1,-1),6),
        ]))
        return tab

    spent_committed=(
        float(summary.get("expenses",0))+
        float(summary.get("pending_commitments",0))+
        float(summary.get("tax_reserve",0))
    )
    approved=summary.get("approved_allocation")
    plan_goals=float((approved or {}).get("goals",0) or 0)
    plan_investments=float((approved or {}).get("investments",0) or 0)
    unallocated=float(summary.get("safe_to_allocate",0) or 0)

    story=[
        Paragraph("Nexus Family OS — Monthly Report",title),
        Paragraph(f"{family_name} | {summary['month']} | through {summary['period_end']}",sub),
        Spacer(1,4*mm),
        Paragraph("At a glance",h),
        rows_table([
            ("Income",money(summary.get("income",0))),
            ("Spent + committed + tax",money(spent_committed)),
            ("True surplus",money(summary.get("true_surplus",0))),
            ("Free after money plan",money(unallocated)),
        ]),
        Paragraph("This month's money plan",h),
    ]

    if approved:
        invested_recorded=float(summary.get("executed_investments",0) or 0)
        story.append(rows_table([
            ("Goals",money(plan_goals)),
            ("Investment plan",money(plan_investments)),
            ("Investments already recorded",money(invested_recorded)),
            ("Still to invest",money(max(plan_investments-invested_recorded,0))),
            ("Still unallocated",money(unallocated)),
        ]))
        goal_lines=(approved or {}).get("goal_allocations") or []
        if goal_lines:
            goal_rows=[("Goal — "+str(x.get("title","Goal")),money(x.get("amount",0))) for x in goal_lines[:8]]
            story += [Spacer(1,2*mm),rows_table(goal_rows)]
    else:
        suggestion=summary.get("suggested_allocation") or {}
        story.append(rows_table([
            ("Suggested goals",money(suggestion.get("goals",0))),
            ("Suggested investments",money(suggestion.get("investments",0))),
            ("Available before plan",money(summary.get("safe_before_plan",0))),
        ]))

    story += [
        Paragraph("Calculation",h),
        rows_table([
            ("Income",money(summary.get("income",0))),
            ("Less expenses",money(-float(summary.get("expenses",0)))),
            ("Less pending commitments",money(-float(summary.get("pending_commitments",0)))),
            ("Less tax provision",money(-float(summary.get("tax_reserve",0)))),
            ("True surplus",money(summary.get("true_surplus",0))),
            ("Less liquidity protected",money(-float(summary.get("liquidity_buffer",0)))),
            ("Available before money plan",money(summary.get("safe_before_plan",0))),
            ("Less assigned in money plan",money(-float(summary.get("plan_committed_total",0)))),
            ("Still unallocated",money(unallocated)),
        ]),
    ]

    investment_lines=summary.get("investment_month_by_head") or []
    story += [
        Paragraph("Investments",h),
        rows_table(
            [(f"This month — {x.get('head','Investment')}",money(x.get("amount",0))) for x in investment_lines]
            + [
                ("Invested this month — total",money(summary.get("investment_month_total",0))),
                ("Portfolio current value — total",money(summary.get("investment_portfolio_total",0))),
            ]
        )
    ]

    tax_lines=summary.get("tax_breakdown") or []
    story += [
        Paragraph("Tax provision",h),
        rows_table(
            [(f"{x.get('member','Member')} — {float(x.get('percent',0)):.1f}% of monthly income",
              money(x.get("tax",0))) for x in tax_lines]
            + [
                ("Tax provision this month",money(summary.get("tax_reserve",0))),
                ("Tax provision financial year to date",money(summary.get("tax_fy_total",0))),
            ]
        )
    ]

    cats=(summary.get("expense_by_category") or [])[:6]
    if cats:
        story += [
            Paragraph("Top spending",h),
            rows_table([(str(x.get("category","Other")),money(x.get("amount",0))) for x in cats])
        ]

    story += [
        Spacer(1,4*mm),
        Paragraph(
            "Nexus keeps planning simple: one monthly money plan. Once approved, the money is reserved immediately. "
            "Recording an investment later only tells Nexus where the money went; it does not allocate it again.",
            sub
        )
    ]

    doc.build(story)
    return buffer.getvalue()

@app.get("/monthly-report.pdf")
def monthly_report_pdf(
    month:str|None=None,
    currency_code:str="INR",
    user:User=Depends(current_user),
    db:Session=Depends(get_db)
):
    summary=monthly_financial_summary_data(month,user,db)
    family=db.query(Family).filter(Family.id==user.family_id).first()
    pdf=_build_monthly_pdf(summary,family.name if family else "Family",currency_code)
    filename=f"nexus-family-report-{summary['month']}.pdf"
    return Response(
        content=pdf,
        media_type="application/pdf",
        headers={"Content-Disposition":f'attachment; filename="{filename}"'}
    )

@app.post("/investments")
def add_investment(payload: InvestmentCreate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if user.role == "viewer":
        raise HTTPException(403, "View-only members cannot add investments")
    if payload.visibility not in VALID_VISIBILITY:
        raise HTTPException(400, "Invalid visibility")
    if payload.risk_level not in {"low","medium","high"}:
        raise HTTPException(400,"risk_level must be low, medium or high")
    row = Investment(
        family_id=user.family_id,
        user_id=user.id,
        asset_type=payload.asset_type,
        name=payload.name,
        invested_amount=payload.invested_amount,
        current_value=payload.current_value,
        contribution_type=payload.contribution_type,
        monthly_contribution=payload.monthly_contribution,
        account_ref=payload.account_ref,
        institution=payload.institution,
        risk_level=payload.risk_level,
        investment_date=payload.investment_date,
        maturity_date=payload.maturity_date,
        units=payload.units,
        status=payload.status,
        source=payload.source,
        note=payload.note,
        visibility=payload.visibility,
        is_active=True
    )
    db.add(row); db.commit(); db.refresh(row)
    return {"id": row.id, "message": "Investment saved"}

@app.put("/investments/{investment_id}")
def update_investment(
    investment_id:int,payload:InvestmentCreate,
    user:User=Depends(current_user),db:Session=Depends(get_db)
):
    row=db.query(Investment).filter(
        Investment.id==investment_id,Investment.family_id==user.family_id
    ).first()
    if not row: raise HTTPException(404,"Investment not found")
    if row.user_id!=user.id and not user.is_admin:
        raise HTTPException(403,"Investment not editable")
    for k,v in payload.model_dump().items():
        setattr(row,k,v)
    db.commit()
    return {"message":"Investment updated"}

def _investment_visibility_query(user:User,db:Session):
    q=db.query(Investment).filter(
        Investment.family_id==user.family_id,Investment.is_active==True
    )
    if user.is_admin:
        q=q.filter(or_(Investment.visibility=="family",Investment.visibility=="admin",Investment.user_id==user.id))
    else:
        q=q.filter(or_(Investment.visibility=="family",Investment.user_id==user.id))
    return q

@app.get("/investments")
def list_investments(user: User = Depends(current_user), db: Session = Depends(get_db)):
    rows=_investment_visibility_query(user,db).order_by(Investment.asset_type,Investment.name).all()
    out=[]
    for r in rows:
        links=db.query(GoalInvestmentLink).filter(
            GoalInvestmentLink.family_id==user.family_id,
            GoalInvestmentLink.investment_id==r.id
        ).all()
        goal_links=[]
        for link in links:
            share=(float(link.earmarked_principal)/float(r.invested_amount)) if r.invested_amount else 0
            goal_links.append({
                "goal_id":link.goal_id,
                "goal_title":link.goal.title if link.goal else "Goal",
                "member":link.goal.user.name if link.goal and link.goal.user else "",
                "earmarked_principal":float(link.earmarked_principal),
                "estimated_current_value":round(float(r.current_value)*share,2)
            })
        tx_count=db.query(func.count(InvestmentTransaction.id)).filter(
            InvestmentTransaction.family_id==user.family_id,
            InvestmentTransaction.investment_id==r.id
        ).scalar() or 0
        out.append({
            "id": r.id, "asset_type": r.asset_type, "name": r.name,
            "invested_amount": r.invested_amount, "current_value": r.current_value,
            "gain_loss": float(r.current_value-r.invested_amount),
            "gain_loss_pct": round(((r.current_value-r.invested_amount)/r.invested_amount*100),2) if r.invested_amount else 0,
            "contribution_type": r.contribution_type,
            "monthly_contribution": r.monthly_contribution,
            "account_ref": r.account_ref,
            "institution":r.institution,
            "risk_level":r.risk_level,
            "investment_date":r.investment_date,
            "maturity_date":r.maturity_date,
            "units":r.units,
            "status":r.status,
            "source":r.source,
            "note": r.note, "visibility": r.visibility,
            "member": r.user.name, "member_id": r.user_id,
            "goal_links":goal_links,
            "earmarked_principal":sum(float(x.earmarked_principal) for x in links),
            "transaction_count":int(tx_count)
        })
    return out

@app.get("/investments/planned-deployment")
def planned_investment_deployment(
    user:User=Depends(current_user),db:Session=Depends(get_db)
):
    if not user.is_admin:
        return []

    # Show only the latest authoritative plan for each month. Historical adjusted rows
    # are ignored so the user never sees duplicate deployment instructions.
    plans=db.query(SurplusAllocationPlan).filter(
        SurplusAllocationPlan.family_id==user.family_id,
        SurplusAllocationPlan.status.in_(["approved","adjusted"])
    ).order_by(SurplusAllocationPlan.month.desc(),SurplusAllocationPlan.id.desc()).all()

    latest_by_month={}
    for p in plans:
        latest_by_month.setdefault(p.month,p)

    out=[]
    current_month=date.today().strftime("%Y-%m")
    plan=latest_by_month.get(current_month)
    if plan is None:
        return out

    used_general=float(db.query(func.coalesce(func.sum(InvestmentTransaction.amount),0)).filter(
        InvestmentTransaction.family_id==user.family_id,
        InvestmentTransaction.surplus_plan_id==plan.id,
        InvestmentTransaction.goal_id.is_(None),
        InvestmentTransaction.transaction_type=="contribution"
    ).scalar() or 0)
    pending_general=max(float(plan.investments or 0)-used_general,0)

    # Only show a task when there is something left to record. Historical plans and
    # completed plans disappear from the working screen automatically.
    if pending_general>0.01:
        out.append({
            "kind":"investment",
            "plan_id":plan.id,
            "month":plan.month,
            "planned_amount":float(plan.investments or 0),
            "executed_amount":used_general,
            "pending_amount":pending_general,
            "status":"pending"
        })
    return out

@app.post("/investments/execute-allocation")
def execute_investment_allocation(
    payload:InvestmentExecutionCreate,
    user:User=Depends(current_user),db:Session=Depends(get_db)
):
    investment=db.query(Investment).filter(
        Investment.id==payload.investment_id,
        Investment.family_id==user.family_id,
        Investment.is_active==True
    ).first()
    if not investment: raise HTTPException(404,"Investment not found")
    if investment.user_id!=user.id and not user.is_admin:
        raise HTTPException(403,"Investment not accessible")

    goal=None
    if payload.goal_id is not None:
        goal=db.query(SavingsGoal).filter(
            SavingsGoal.id==payload.goal_id,
            SavingsGoal.family_id==user.family_id,
            SavingsGoal.is_active==True
        ).first()
        if not goal: raise HTTPException(404,"Goal not found")

    plan=None
    if payload.surplus_plan_id is not None:
        plan=db.query(SurplusAllocationPlan).filter(
            SurplusAllocationPlan.id==payload.surplus_plan_id,
            SurplusAllocationPlan.family_id==user.family_id,
            SurplusAllocationPlan.status.in_(["approved","adjusted"])
        ).first()
        if not plan: raise HTTPException(404,"Approved surplus plan not found")

        already=float(db.query(func.coalesce(func.sum(InvestmentTransaction.amount),0)).filter(
            InvestmentTransaction.family_id==user.family_id,
            InvestmentTransaction.surplus_plan_id==plan.id,
            InvestmentTransaction.goal_id==payload.goal_id,
            InvestmentTransaction.transaction_type=="contribution"
        ).scalar() or 0)

        if payload.goal_id is None:
            allowed=float(plan.investments or 0)
        else:
            gl=db.query(SurplusGoalAllocation).filter(
                SurplusGoalAllocation.plan_id==plan.id,
                SurplusGoalAllocation.goal_id==payload.goal_id
            ).first()
            if not gl: raise HTTPException(400,"This goal is not part of the selected surplus plan")
            allowed=float(gl.amount or 0)

        if already+payload.amount>allowed+0.01:
            raise HTTPException(
                400,
                f"Execution exceeds remaining planned allocation. Remaining: {max(allowed-already,0):.2f}"
            )

    tx=InvestmentTransaction(
        family_id=user.family_id,user_id=user.id,
        investment_id=investment.id,
        transaction_type="contribution",
        amount=payload.amount,transaction_date=payload.transaction_date,
        goal_id=payload.goal_id,surplus_plan_id=payload.surplus_plan_id,
        note=payload.note.strip()
    )
    db.add(tx)

    investment.invested_amount=float(investment.invested_amount or 0)+payload.amount
    investment.current_value=float(investment.current_value or 0)+payload.amount
    if investment.investment_date is None:
        investment.investment_date=payload.transaction_date

    if goal is not None:
        link=db.query(GoalInvestmentLink).filter(
            GoalInvestmentLink.family_id==user.family_id,
            GoalInvestmentLink.goal_id==goal.id,
            GoalInvestmentLink.investment_id==investment.id
        ).first()
        if link is None:
            link=GoalInvestmentLink(
                family_id=user.family_id,goal_id=goal.id,
                investment_id=investment.id,earmarked_principal=0
            )
            db.add(link)
        link.earmarked_principal=float(link.earmarked_principal or 0)+payload.amount

        # Execution is the moment the planned goal allocation becomes real saving.
        gc=GoalContribution(
            family_id=user.family_id,goal_id=goal.id,user_id=user.id,
            amount=payload.amount,contribution_date=payload.transaction_date,
            source=f"Investment: {investment.name}",
            note=payload.note.strip() or "Executed from monthly surplus plan"
        )
        db.add(gc)

    db.commit();db.refresh(tx)
    return {
        "id":tx.id,
        "message":"Investment allocation executed",
        "investment_id":investment.id,
        "goal_id":payload.goal_id
    }

@app.post("/investments/{investment_id}/value")
def update_investment_value(
    investment_id:int,payload:InvestmentValueUpdate,
    user:User=Depends(current_user),db:Session=Depends(get_db)
):
    row=db.query(Investment).filter(
        Investment.id==investment_id,Investment.family_id==user.family_id
    ).first()
    if not row: raise HTTPException(404,"Investment not found")
    if row.user_id!=user.id and not user.is_admin:
        raise HTTPException(403,"Investment not editable")
    row.current_value=payload.current_value
    db.commit()
    return {"message":"Current value updated"}

@app.get("/investments/{investment_id}/transactions")
def investment_transactions(
    investment_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)
):
    row=db.query(Investment).filter(
        Investment.id==investment_id,Investment.family_id==user.family_id
    ).first()
    if not row: raise HTTPException(404,"Investment not found")
    txs=db.query(InvestmentTransaction).filter(
        InvestmentTransaction.family_id==user.family_id,
        InvestmentTransaction.investment_id==investment_id
    ).order_by(InvestmentTransaction.transaction_date.desc(),InvestmentTransaction.id.desc()).all()
    return [{
        "id":x.id,"transaction_type":x.transaction_type,
        "amount":x.amount,"transaction_date":x.transaction_date,
        "goal_id":x.goal_id,
        "goal_title":x.goal.title if x.goal else None,
        "surplus_plan_id":x.surplus_plan_id,
        "note":x.note
    } for x in txs]

@app.post("/investments/link-goal")
def link_investment_to_goal(
    payload:GoalInvestmentLinkCreate,
    user:User=Depends(current_user),db:Session=Depends(get_db)
):
    investment=db.query(Investment).filter(
        Investment.id==payload.investment_id,
        Investment.family_id==user.family_id
    ).first()
    goal=db.query(SavingsGoal).filter(
        SavingsGoal.id==payload.goal_id,
        SavingsGoal.family_id==user.family_id,
        SavingsGoal.is_active==True
    ).first()
    if not investment or not goal: raise HTTPException(404,"Investment or goal not found")
    existing=db.query(GoalInvestmentLink).filter(
        GoalInvestmentLink.family_id==user.family_id,
        GoalInvestmentLink.goal_id==goal.id,
        GoalInvestmentLink.investment_id==investment.id
    ).first()
    if existing:
        existing.earmarked_principal=payload.earmarked_principal
    else:
        db.add(GoalInvestmentLink(
            family_id=user.family_id,goal_id=goal.id,
            investment_id=investment.id,
            earmarked_principal=payload.earmarked_principal
        ))
    db.commit()
    return {"message":"Investment linked to goal"}

@app.get("/goal-investment-summary")
def goal_investment_summary(
    user:User=Depends(current_user),db:Session=Depends(get_db)
):
    goals=list_goals(user,db)
    out=[]
    for g in goals:
        links=db.query(GoalInvestmentLink).filter(
            GoalInvestmentLink.family_id==user.family_id,
            GoalInvestmentLink.goal_id==g["id"]
        ).all()
        principal=0.0; current=0.0
        investment_rows=[]
        for link in links:
            inv=link.investment
            if inv is None or not inv.is_active: continue
            p=float(link.earmarked_principal or 0)
            share=p/float(inv.invested_amount) if inv.invested_amount else 0
            cv=float(inv.current_value or 0)*share
            principal+=p;current+=cv
            investment_rows.append({
                "investment_id":inv.id,"name":inv.name,"asset_type":inv.asset_type,
                "risk_level":inv.risk_level,
                "earmarked_principal":p,"estimated_current_value":round(cv,2),
                "maturity_date":inv.maturity_date
            })
        months=g.get("months_left")
        if months is None:
            glide_status="No target date"
            glide_action="Set a target date so Nexus can plan when to de-risk goal investments."
        elif months>36:
            glide_status="Growth window"
            glide_action="Goal is still long-term. Keep monitoring risk and progress; no near-term de-risking signal."
        elif months>12:
            glide_status="Balanced window"
            glide_action="Begin reviewing whether the portfolio risk still matches the remaining goal horizon."
        elif months>3:
            glide_status="Start de-risking"
            glide_action="Goal is within a year. Consider progressively protecting the amount that will be needed."
        else:
            glide_status="Keep liquid"
            glide_action="Goal is near. Prioritize capital availability over market exposure for the required amount."

        risk_warning=False
        if months is not None:
            for invrow in investment_rows:
                risk=str(invrow.get("risk_level") or "medium").lower()
                if (months<=12 and risk=="high") or (months<=3 and risk in {"medium","high"}):
                    risk_warning=True
                    break

        out.append({
            "goal_id":g["id"],"title":g["title"],"member":g["member"],
            "target_date":g["target_date"],"months_left":g["months_left"],
            "goal_target":g["target_amount"],
            "invested_principal":principal,
            "investment_value":round(current,2),
            "investment_gain_loss":round(current-principal,2),
            "glide_status":glide_status,
            "glide_action":glide_action,
            "risk_warning":risk_warning,
            "investments":investment_rows
        })
    return out

@app.delete("/investments/{investment_id}")
def delete_investment(investment_id: int, user: User = Depends(current_user), db: Session = Depends(get_db)):
    row = db.query(Investment).filter(Investment.id == investment_id, Investment.family_id == user.family_id).first()
    if not row:
        raise HTTPException(404, "Investment not found")
    if row.user_id != user.id and not user.is_admin:
        raise HTTPException(403, "You can delete only your own investment")
    row.is_active=False
    db.commit()
    return {"message": "Investment archived"}

@app.get("/wealth-summary")
def wealth_summary(user: User = Depends(current_user), db: Session = Depends(get_db)):
    rows=_investment_visibility_query(user,db).all()
    invested=sum(float(r.invested_amount) for r in rows)
    current=sum(float(r.current_value) for r in rows)
    monthly=sum(float(r.monthly_contribution or 0) for r in rows if r.contribution_type=="sip")
    by_type={}
    by_risk={}
    goal_earmarked=0.0
    for r in rows:
        by_type[r.asset_type]=by_type.get(r.asset_type,0.0)+float(r.current_value)
        by_risk[r.risk_level]=by_risk.get(r.risk_level,0.0)+float(r.current_value)
        goal_earmarked+=float(db.query(func.coalesce(func.sum(GoalInvestmentLink.earmarked_principal),0)).filter(
            GoalInvestmentLink.family_id==user.family_id,
            GoalInvestmentLink.investment_id==r.id
        ).scalar() or 0)
    planned=planned_investment_deployment(user,db) if user.is_admin else []
    planned_pending=sum(float(x["pending_amount"]) for x in planned)
    return {
        "invested_amount":invested,
        "current_value":current,
        "gain_loss":current-invested,
        "gain_loss_pct":round(((current-invested)/invested*100),2) if invested else 0,
        "monthly_sip_commitment":monthly,
        "goal_earmarked_principal":goal_earmarked,
        "planned_pending":planned_pending,
        "asset_mix":[{"asset_type":k,"current_value":v} for k,v in sorted(by_type.items(),key=lambda x:x[1],reverse=True)],
        "risk_mix":[{"risk_level":k,"current_value":v} for k,v in sorted(by_risk.items(),key=lambda x:x[1],reverse=True)]
    }


@app.post("/credit-cards")
def add_credit_card(payload: CreditCardCreate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if user.role == "viewer": raise HTTPException(403, "View-only members cannot add cards")
    if payload.visibility not in VALID_VISIBILITY: raise HTTPException(400, "Invalid visibility")
    row = CreditCardAccount(family_id=user.family_id, user_id=user.id, **payload.model_dump())
    db.add(row); db.commit(); db.refresh(row)
    return {"id": row.id, "message": "Credit card saved"}

@app.put("/credit-cards/{card_id}")
def update_credit_card(card_id:int,payload:CreditCardCreate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(CreditCardAccount).filter(CreditCardAccount.id==card_id,CreditCardAccount.family_id==user.family_id).first()
    if not row: raise HTTPException(404,"Card not found")
    if row.user_id!=user.id: raise HTTPException(403,"You can edit only your own card")
    for k,v in payload.model_dump().items(): setattr(row,k,v)
    db.commit();return {"message":"Credit card updated"}

@app.get("/credit-cards")
def list_credit_cards(user: User = Depends(current_user), db: Session = Depends(get_db)):
    q = db.query(CreditCardAccount).filter(CreditCardAccount.family_id == user.family_id, CreditCardAccount.is_active == True)
    if user.is_admin:
        q = q.filter(or_(CreditCardAccount.visibility=="family", CreditCardAccount.visibility=="admin", CreditCardAccount.user_id==user.id))
    else:
        q = q.filter(or_(CreditCardAccount.visibility=="family", CreditCardAccount.user_id==user.id))
    rows=q.order_by(CreditCardAccount.card_name).all()
    return [{
        "id":r.id,"card_name":r.card_name,"bank_name":r.bank_name,"last4":r.last4,
        "credit_limit":r.credit_limit,"current_outstanding":r.current_outstanding,
        "available_limit":max(float(r.credit_limit-r.current_outstanding),0),
        "utilization_pct":round((r.current_outstanding/r.credit_limit*100),1) if r.credit_limit else 0,
        "billing_day":r.billing_day,"due_day":r.due_day,"minimum_due":r.minimum_due,
        "statement_due":r.statement_due,"payment_plan":r.payment_plan,
        "custom_planned_payment":r.custom_planned_payment,
        "planned_payment":_planned_card_payment(r),
        "member":r.user.name,"member_id":r.user_id,"visibility":r.visibility
    } for r in rows]

@app.delete("/credit-cards/{card_id}")
def delete_credit_card(card_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(CreditCardAccount).filter(CreditCardAccount.id==card_id,CreditCardAccount.family_id==user.family_id).first()
    if not row: raise HTTPException(404,"Card not found")
    if row.user_id!=user.id: raise HTTPException(403,"You can delete only your own card")
    db.delete(row);db.commit();return {"message":"Card deleted"}

@app.post("/loans")
def add_loan(payload: LoanCreate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if user.role == "viewer": raise HTTPException(403, "View-only members cannot add loans")
    if payload.visibility not in VALID_VISIBILITY: raise HTTPException(400, "Invalid visibility")
    row=LoanAccount(family_id=user.family_id,user_id=user.id,**payload.model_dump())
    db.add(row);db.commit();db.refresh(row)
    return {"id":row.id,"message":"Loan saved"}

@app.put("/loans/{loan_id}")
def update_loan(loan_id:int,payload:LoanCreate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(LoanAccount).filter(LoanAccount.id==loan_id,LoanAccount.family_id==user.family_id).first()
    if not row: raise HTTPException(404,"Loan not found")
    if row.user_id!=user.id: raise HTTPException(403,"You can edit only your own loan")
    for k,v in payload.model_dump().items(): setattr(row,k,v)
    db.commit();return {"message":"Loan updated"}

@app.get("/loans")
def list_loans(user:User=Depends(current_user),db:Session=Depends(get_db)):
    q=db.query(LoanAccount).filter(LoanAccount.family_id==user.family_id,LoanAccount.is_active==True)
    if user.is_admin:q=q.filter(or_(LoanAccount.visibility=="family",LoanAccount.visibility=="admin",LoanAccount.user_id==user.id))
    else:q=q.filter(or_(LoanAccount.visibility=="family",LoanAccount.user_id==user.id))
    rows=q.order_by(LoanAccount.loan_name).all()
    return [{
        "id":r.id,"loan_name":r.loan_name,"lender":r.lender,"loan_type":r.loan_type,
        "outstanding_principal":r.outstanding_principal,"emi_amount":r.emi_amount,
        "interest_rate":r.interest_rate,"remaining_months":r.remaining_months,
        "emi_day":r.emi_day,"member":r.user.name,"member_id":r.user_id,"visibility":r.visibility
    } for r in rows]

@app.delete("/loans/{loan_id}")
def delete_loan(loan_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(LoanAccount).filter(LoanAccount.id==loan_id,LoanAccount.family_id==user.family_id).first()
    if not row: raise HTTPException(404,"Loan not found")
    if row.user_id!=user.id: raise HTTPException(403,"You can delete only your own loan")
    db.delete(row);db.commit();return {"message":"Loan deleted"}

@app.post("/financial-bills")
def add_financial_bill(payload: BillCreate, user: User = Depends(current_user), db: Session = Depends(get_db)):
    if user.role == "viewer": raise HTTPException(403, "View-only members cannot add bills")
    if payload.visibility not in VALID_VISIBILITY: raise HTTPException(400, "Invalid visibility")
    row=FinancialBill(family_id=user.family_id,user_id=user.id,**payload.model_dump(),status="pending")
    db.add(row);db.commit();db.refresh(row)
    return {"id":row.id,"message":"Bill saved"}

@app.put("/financial-bills/{bill_id}")
def update_financial_bill(bill_id:int,payload:BillCreate,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(FinancialBill).filter(FinancialBill.id==bill_id,FinancialBill.family_id==user.family_id).first()
    if not row: raise HTTPException(404,"Bill not found")
    if row.user_id!=user.id: raise HTTPException(403,"You can edit only your own bill")
    for k,v in payload.model_dump().items(): setattr(row,k,v)
    db.commit();return {"message":"Bill updated"}

@app.get("/financial-bills")
def list_financial_bills(user:User=Depends(current_user),db:Session=Depends(get_db)):
    q=db.query(FinancialBill).filter(FinancialBill.family_id==user.family_id)
    if user.is_admin:q=q.filter(or_(FinancialBill.visibility=="family",FinancialBill.visibility=="admin",FinancialBill.user_id==user.id))
    else:q=q.filter(or_(FinancialBill.visibility=="family",FinancialBill.user_id==user.id))
    rows=q.order_by(FinancialBill.due_date).all()
    today=date.today()
    return [{
        "id":r.id,"title":r.title,"bill_type":r.bill_type,"amount":r.amount,"due_date":r.due_date,
        "frequency":r.frequency,"payment_mode":r.payment_mode,
        "status":("overdue" if r.status=="pending" and r.due_date<today else r.status),
        "member":r.user.name,"member_id":r.user_id,"visibility":r.visibility
    } for r in rows]

@app.post("/financial-bills/{bill_id}/mark-paid")
def mark_bill_paid(bill_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(FinancialBill).filter(FinancialBill.id==bill_id,FinancialBill.family_id==user.family_id).first()
    if not row: raise HTTPException(404,"Bill not found")
    if row.user_id!=user.id: raise HTTPException(403,"Only the bill owner can mark it paid")
    row.status="paid";db.commit();return {"message":"Bill marked paid"}

@app.delete("/financial-bills/{bill_id}")
def delete_bill(bill_id:int,user:User=Depends(current_user),db:Session=Depends(get_db)):
    row=db.query(FinancialBill).filter(FinancialBill.id==bill_id,FinancialBill.family_id==user.family_id).first()
    if not row: raise HTTPException(404,"Bill not found")
    if row.user_id!=user.id: raise HTTPException(403,"You can delete only your own bill")
    db.delete(row);db.commit();return {"message":"Bill deleted"}

@app.get("/financial-calendar")
def financial_calendar(user:User=Depends(current_user),db:Session=Depends(get_db)):
    today=date.today()
    items=[]

    # Active recurring monthly commitments
    for r in recurring_list(user,db):
        if r["status"]!="paid":
            due_day=min(int(r["due_day"]),28)
            due=today.replace(day=due_day)
            if due<today:
                if today.month==12: due=date(today.year+1,1,due_day)
                else: due=date(today.year,today.month+1,due_day)
            items.append({"kind":"recurring","id":r["id"],"title":r["title"],"amount":r["amount"],"due_date":due.isoformat(),
                          "status":r["status"],"member":r["member"],"member_id":r["member_id"],"payment_mode":r["payment_mode"]})

    # Loans
    for r in list_loans(user,db):
        day=min(int(r["emi_day"]),28)
        due=today.replace(day=day)
        if due<today:
            if today.month==12: due=date(today.year+1,1,day)
            else: due=date(today.year,today.month+1,day)
        items.append({"kind":"loan","id":r["id"],"title":r["loan_name"],"amount":r["emi_amount"],"due_date":due.isoformat(),
                      "status":"pending","member":r["member"],"member_id":r["member_id"],"payment_mode":"Bank Debit"})

    # Credit cards
    for r in list_credit_cards(user,db):
        day=min(int(r["due_day"]),28)
        due=today.replace(day=day)
        if due<today:
            if today.month==12: due=date(today.year+1,1,day)
            else: due=date(today.year,today.month+1,day)
        planned=float(r.get("planned_payment") or 0)
        if planned>0:
            items.append({"kind":"credit_card","id":r["id"],"title":r["card_name"],"amount":planned,"due_date":due.isoformat(),
                          "status":"pending","member":r["member"],"member_id":r["member_id"],"payment_mode":"Bank Debit",
                          "statement_due":r.get("statement_due",0),"outstanding":r.get("current_outstanding",0),
                          "payment_plan":r.get("payment_plan","full")})

    # Other bills
    for r in list_financial_bills(user,db):
        if r["status"]!="paid":
            items.append({"kind":"bill","id":r["id"],"title":r["title"],"amount":r["amount"],"due_date":str(r["due_date"]),
                          "status":r["status"],"member":r["member"],"member_id":r["member_id"],"payment_mode":r["payment_mode"]})

    items.sort(key=lambda x:x["due_date"])
    return {"upcoming":items[:50],"total_upcoming":sum(float(x["amount"] or 0) for x in items)}

@app.get("/intelligence")
def intelligence(user:User=Depends(current_user),db:Session=Depends(get_db)):
    today=date.today()
    alerts=[]

    # Upcoming obligations: exact amounts and dates from the financial calendar.
    cal=financial_calendar(user,db)
    upcoming=cal.get("upcoming",[])
    for x in upcoming:
        try: due=date.fromisoformat(str(x.get("due_date")))
        except Exception: continue
        days=(due-today).days
        amount=float(x.get("amount") or 0)
        if days<=7:
            urgency="critical" if days<=2 else "warning"
            when="today" if days==0 else ("tomorrow" if days==1 else f"in {days} days")
            alerts.append({
                "type":"payment","severity":urgency,
                "title":f"{x.get('title','Payment')} due {when}",
                "message":f"₹{amount:,.0f} is planned for {due.strftime('%d %b')}.",
                "amount":amount,"due_date":due.isoformat(),
                "source_kind":x.get("kind"),"source_id":x.get("id"),
                "member_id":x.get("member_id"),"payment_mode":x.get("payment_mode","Bank Debit"),
                "action":"Keep sufficient balance ready before the due date."
            })

    # Cash-flow intelligence.
    cf=cash_flow(user,db)
    income=float(cf.get("income") or 0)
    spent=float(cf.get("expenses") or 0)
    pending=float(cf.get("pending_commitments") or 0)
    free=float(cf.get("free_cash_after_commitments") or 0)
    planned_cards=float(cf.get("planned_card_payments") or 0)
    if free<0:
        alerts.append({
            "type":"cash_flow","severity":"critical","title":"Cash-flow shortfall projected",
            "message":f"Income ₹{income:,.0f} minus spending ₹{spent:,.0f} and pending commitments ₹{pending:,.0f} leaves ₹{free:,.0f}.",
            "amount":free,"action":"Review discretionary spending or revise upcoming payment plans."
        })
    elif income>0 and free/income<0.15:
        alerts.append({
            "type":"cash_flow","severity":"warning","title":"Low free-cash buffer",
            "message":f"Only ₹{free:,.0f} remains after current spending and planned commitments.",
            "amount":free,"action":"Preserve a buffer before taking on additional discretionary expenses."
        })
    elif planned_cards>0:
        alerts.append({
            "type":"cash_flow","severity":"info","title":"Credit-card payment plan included",
            "message":f"₹{planned_cards:,.0f} of planned card payments is included in this month's cash-flow commitments.",
            "amount":planned_cards,"action":"Update each card plan when the latest statement arrives."
        })

    # Budget intelligence, including simple month-end projection.
    a=analytics(user,db)
    family_budget=float(a.get("family_budget") or 0)
    projected=float(a.get("projected_month_end") or 0)
    month_total=float(a.get("month_total") or 0)
    if family_budget>0 and projected>family_budget:
        over=projected-family_budget
        alerts.append({
            "type":"budget","severity":"warning","title":"Monthly budget likely to be exceeded",
            "message":f"Current pace projects ₹{projected:,.0f} against a ₹{family_budget:,.0f} budget — about ₹{over:,.0f} over.",
            "amount":over,"action":"Reduce flexible categories for the rest of the month."
        })
    for x in a.get("category_budgets",[]):
        used=float(x.get("used_pct") or 0)
        if used>=90:
            sev="critical" if used>=100 else "warning"
            alerts.append({
                "type":"budget","severity":sev,"title":f"{x.get('category')} budget at {used:.0f}%",
                "message":f"₹{float(x.get('spent') or 0):,.0f} spent against ₹{float(x.get('budget') or 0):,.0f}.",
                "amount":float(x.get("spent") or 0),"action":"Review this category before further spending."
            })
    for x in a.get("member_mix",[]):
        budget=float(x.get("budget") or 0)
        used=float(x.get("used_pct") or 0)
        projected_member=float(x.get("projected_month_end") or 0)
        if budget>0 and (used>=80 or projected_member>budget):
            sev="critical" if used>=100 else "warning"
            alerts.append({
                "type":"member_budget","severity":sev,
                "title":f"{x.get('member')} budget pressure",
                "message":f"₹{float(x.get('amount') or 0):,.0f} spent of ₹{budget:,.0f}; current pace projects ₹{projected_member:,.0f}.",
                "amount":float(x.get("amount") or 0),
                "member_id":x.get("member_id"),
                "action":"Review this member's remaining monthly budget."
            })

    # Highest-priority first; keep dashboard compact.
    rank={"critical":0,"warning":1,"info":2}
    alerts.sort(key=lambda x:(rank.get(x.get("severity"),9),x.get("due_date","9999-12-31")))
    critical=sum(1 for x in alerts if x.get("severity")=="critical")
    warning=sum(1 for x in alerts if x.get("severity")=="warning")
    return {
        "generated_on":today.isoformat(),
        "summary":{"critical":critical,"warning":warning,"total":len(alerts)},
        "cash_flow":{
            "income":income,"spent":spent,"pending_commitments":pending,
            "planned_card_payments":planned_cards,"free_cash":free
        },
        "alerts":alerts[:12]
    }

@app.get("/analytics")
def analytics(user: User = Depends(current_user), db: Session = Depends(get_db)):
    today = date.today()
    month_start = today.replace(day=1)
    days_elapsed = max(today.day, 1)
    days_in_month = calendar.monthrange(today.year, today.month)[1]
    base = [Expense.family_id == user.family_id, visible_expense_filter(user)]

    # Daily trend for current month.
    daily_rows = db.query(
        Expense.expense_date, func.coalesce(func.sum(Expense.amount), 0)
    ).filter(
        *base,
        Expense.expense_date >= month_start,
        Expense.expense_date <= today
    ).group_by(Expense.expense_date).order_by(Expense.expense_date).all()
    daily_map = {d: float(a or 0) for d, a in daily_rows}
    daily_trend = []
    d = month_start
    while d <= today:
        daily_trend.append({"date": d.isoformat(), "amount": daily_map.get(d, 0.0)})
        d += timedelta(days=1)

    month_total = float(sum(x["amount"] for x in daily_trend))
    daily_average = round(month_total / days_elapsed, 2)
    projected_month_end = round(daily_average * days_in_month, 2)

    category_rows = db.query(
        Category.name, func.coalesce(func.sum(Expense.amount), 0)
    ).join(Expense, Expense.category_id == Category.id).filter(
        *base,
        Expense.expense_date >= month_start,
        Expense.expense_date <= today
    ).group_by(Category.name).order_by(func.sum(Expense.amount).desc()).all()
    category_mix = [{"category": n, "amount": float(a or 0)} for n, a in category_rows]

    payment_rows = db.query(
        Expense.payment_mode, func.coalesce(func.sum(Expense.amount), 0)
    ).filter(
        *base,
        Expense.expense_date >= month_start,
        Expense.expense_date <= today
    ).group_by(Expense.payment_mode).order_by(func.sum(Expense.amount).desc()).all()
    payment_mix = [{"payment_mode": n or "Other", "amount": float(a or 0)} for n, a in payment_rows]

    member_rows = db.query(
        User.id, User.name, func.coalesce(func.sum(Expense.amount), 0)
    ).join(Expense, Expense.user_id == User.id).filter(
        *base,
        Expense.expense_date >= month_start,
        Expense.expense_date <= today
    ).group_by(User.id,User.name).order_by(func.sum(Expense.amount).desc()).all()

    month_key = today.strftime("%Y-%m")
    budgets = db.query(Budget).filter(
        Budget.family_id == user.family_id,
        Budget.month == month_key
    ).all()

    member_budget_map={int(b.scope_id):float(b.amount) for b in budgets if b.scope_type=="member" and b.scope_id}
    member_mix=[]
    for uid,name,amt in member_rows:
        spent=float(amt or 0)
        budget=float(member_budget_map.get(int(uid),0))
        used_pct=round(spent/budget*100,1) if budget>0 else 0.0
        projected_member=round(spent/max(days_elapsed,1)*days_in_month,2)
        member_mix.append({
            "member_id":int(uid),"member":name,"amount":spent,
            "budget":budget,"remaining":budget-spent if budget>0 else 0.0,
            "used_pct":used_pct,"projected_month_end":projected_member,
            "projected_over_budget":max(projected_member-budget,0) if budget>0 else 0.0
        })

    family_budget = next((float(b.amount) for b in budgets if b.scope_type == "family"), 0.0)
    family_budget_used_pct = round(month_total / family_budget * 100, 1) if family_budget > 0 else 0.0

    category_budget_rows = []
    for b in budgets:
        if b.scope_type != "category" or not b.scope_id:
            continue
        cat = db.query(Category).filter(
            Category.id == b.scope_id, Category.family_id == user.family_id
        ).first()
        if not cat:
            continue
        spent = next((x["amount"] for x in category_mix if x["category"] == cat.name), 0.0)
        category_budget_rows.append({
            "category": cat.name,
            "budget": float(b.amount),
            "spent": float(spent),
            "used_pct": round((spent / float(b.amount) * 100), 1) if b.amount else 0.0
        })

    payment_limit_rows = []
    for b in budgets:
        if b.scope_type != "payment_mode" or not b.scope_key:
            continue
        spent = next((x["amount"] for x in payment_mix if x["payment_mode"] == b.scope_key), 0.0)
        payment_limit_rows.append({
            "payment_mode": b.scope_key,
            "limit": float(b.amount),
            "spent": float(spent),
            "used_pct": round((spent / float(b.amount) * 100), 1) if b.amount else 0.0
        })

    top_category = category_mix[0] if category_mix else {"category": "—", "amount": 0.0}
    top_payment_mode = payment_mix[0] if payment_mix else {"payment_mode": "—", "amount": 0.0}

    previous_month_end = month_start - timedelta(days=1)
    previous_month_start = previous_month_end.replace(day=1)
    previous_total = db.query(func.coalesce(func.sum(Expense.amount), 0)).filter(
        *base,
        Expense.expense_date >= previous_month_start,
        Expense.expense_date <= previous_month_end
    ).scalar()
    previous_total = float(previous_total or 0)
    month_change_pct = round(((month_total - previous_total) / previous_total * 100), 1) if previous_total > 0 else None

    return {
        "month_total": month_total,
        "daily_average": daily_average,
        "projected_month_end": projected_month_end,
        "days_elapsed": days_elapsed,
        "days_in_month": days_in_month,
        "previous_month_total": previous_total,
        "month_change_pct": month_change_pct,
        "family_budget": family_budget,
        "family_budget_used_pct": family_budget_used_pct,
        "top_category": top_category,
        "top_payment_mode": top_payment_mode,
        "daily_trend": daily_trend,
        "category_mix": category_mix,
        "payment_mix": payment_mix,
        "member_mix": member_mix,
        "category_budgets": category_budget_rows,
        "payment_limits": payment_limit_rows,
    }

@app.get("/dashboard")
def dashboard(user: User = Depends(current_user), db: Session = Depends(get_db)):
    today = date.today(); month_start = today.replace(day=1); month_key = today.strftime("%Y-%m")
    base = [Expense.family_id == user.family_id, visible_expense_filter(user)]
    month_total = db.query(func.coalesce(func.sum(Expense.amount), 0)).filter(*base, Expense.expense_date >= month_start, Expense.expense_date <= today).scalar()
    today_total = db.query(func.coalesce(func.sum(Expense.amount), 0)).filter(*base, Expense.expense_date == today).scalar()
    category_rows = db.query(Category.name, func.sum(Expense.amount)).join(Expense, Expense.category_id == Category.id).filter(
        *base, Expense.expense_date >= month_start, Expense.expense_date <= today).group_by(Category.name).order_by(func.sum(Expense.amount).desc()).all()
    member_rows = db.query(User.name, func.sum(Expense.amount)).join(Expense, Expense.user_id == User.id).filter(
        *base, Expense.expense_date >= month_start, Expense.expense_date <= today).group_by(User.name).order_by(func.sum(Expense.amount).desc()).all()
    family_budget = db.query(Budget).filter(Budget.family_id == user.family_id, Budget.month == month_key,
        Budget.scope_type == "family", Budget.scope_id == None).first()
    budget_amount = float(family_budget.amount) if family_budget else 0.0
    recent_rows = db.query(Expense).filter(
        Expense.family_id == user.family_id,
        visible_expense_filter(user)
    ).order_by(
        Expense.expense_date.desc(),
        Expense.id.desc()
    ).limit(5).all()

    return {
        "today_total": float(today_total or 0), "month_total": float(month_total or 0),
        "family_budget": budget_amount,
        "budget_used_pct": round((float(month_total or 0) / budget_amount * 100), 1) if budget_amount > 0 else 0,
        "category_totals": [{"category": n, "amount": float(a)} for n, a in category_rows],
        "member_totals": [{"member": n, "amount": float(a)} for n, a in member_rows],
        "recent": [serialize_expense(r) for r in recent_rows]
    }
