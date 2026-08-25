import re
from datetime import timedelta

def normalize_text(value: str) -> str:
    value=(value or "").lower().strip()
    value=re.sub(r"\s+"," ",value)
    return value

def classify_basic(direction: str, merchant: str):
    text=normalize_text(merchant)
    if direction=="debit":
        if any(x in text for x in ("emi","loan","homeloan","personal loan")):
            return "loan_payment",0.92
        if any(x in text for x in ("mutual fund","sip","zerodha","groww","broker","investment")):
            return "investment",0.90
        if any(x in text for x in ("transfer","imps","neft","rtgs")):
            return "transfer",0.72
        return "expense",0.84
    if any(x in text for x in ("refund","reversal","reversed","cashback")):
        return "refund",0.93
    if any(x in text for x in ("loan disb","loan credited","loan amount")):
        return "loan",0.92
    if any(x in text for x in ("transfer","imps","neft","rtgs")):
        return "transfer",0.72
    return "income",0.72

def apply_rules(direction, merchant, account_hint, rules):
    merchant_norm=normalize_text(merchant)
    account=(account_hint or "").strip()
    for r in rules:
        if not getattr(r,"is_active",True):
            continue
        pattern=(getattr(r,"pattern","") or "").lower()
        if r.rule_type=="account" and account and pattern==account.lower():
            scope=getattr(r,"account_scope","personal") or "personal"
            if scope=="business":
                return "ignore",0.995,r
            if scope=="own_transfer":
                return "transfer",0.995,r
            if getattr(r,"classification",""):
                return r.classification,0.98,r
        if r.rule_type=="merchant" and pattern and pattern in merchant_norm:
            if getattr(r,"classification",""):
                return r.classification,min(0.995,0.86+0.03*getattr(r,"confirmations",1)),r
    cls,confidence=classify_basic(direction,merchant)
    return cls,confidence,None

def opposite_pair_query(db, Candidate, family_id, user_id, item):
    return db.query(Candidate).filter(
        Candidate.family_id==family_id,
        Candidate.user_id==user_id,
        Candidate.amount==float(item.amount),
        Candidate.direction!=item.direction,
        Candidate.sms_date>=item.sms_date-timedelta(minutes=10),
        Candidate.sms_date<=item.sms_date+timedelta(minutes=10)
    ).order_by(Candidate.sms_date.desc()).first()
