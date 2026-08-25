from datetime import date, datetime
from pydantic import BaseModel, EmailStr, Field

class RegisterRequest(BaseModel):
    name: str = Field(min_length=2, max_length=120)
    email: EmailStr
    password: str = Field(min_length=6)
    family_name: str = Field(min_length=2, max_length=120)
    currency_code: str = "INR"

class CurrencyUpdate(BaseModel):
    currency_code: str

class LoginRequest(BaseModel):
    email: EmailStr
    password: str

class InviteRequest(BaseModel):
    email: EmailStr
    role: str = "member"

class CloudInviteAcceptRequest(BaseModel):
    invite_code: str

class JoinFamilyRequest(BaseModel):
    name: str = Field(min_length=2, max_length=120)
    email: EmailStr
    password: str = Field(min_length=6)
    invite_code: str = Field(min_length=4, max_length=20)

class ExpenseCreate(BaseModel):
    category_id: int
    amount: float = Field(gt=0)
    expense_date: date
    payment_mode: str = "UPI"
    note: str = ""
    visibility: str = "family"
    paid_by_user_id: int | None = None
    source: str = "manual"

class ExpenseUpdate(ExpenseCreate):
    pass

class BudgetUpsert(BaseModel):
    month: str = Field(pattern=r"^\d{4}-\d{2}$")
    scope_type: str = "family"
    scope_id: int | None = None
    scope_key: str | None = None
    amount: float = Field(gt=0)


class IncomeCreate(BaseModel):
    amount: float = Field(gt=0)
    income_date: date
    source_name: str = Field(min_length=1, max_length=120)
    income_type: str = "Salary"
    payment_mode: str = "Bank Transfer"
    note: str = ""
    visibility: str = "family"

class RecurringExpenseCreate(BaseModel):
    category_id: int
    title: str = Field(min_length=1, max_length=120)
    amount: float = Field(gt=0)
    frequency: str = "monthly"
    due_day: int = Field(ge=1, le=31)
    payment_mode: str = "UPI"
    visibility: str = "family"


class RecurringPaymentCreate(BaseModel):
    paid_date: date
    paid_amount: float | None = Field(default=None, gt=0)
    payment_mode: str | None = None
    source: str = "manual"


class InvestmentCreate(BaseModel):
    asset_type: str
    name: str = Field(min_length=1, max_length=160)
    invested_amount: float = Field(ge=0)
    current_value: float = Field(ge=0)
    contribution_type: str = "lumpsum"
    monthly_contribution: float = Field(default=0, ge=0)
    account_ref: str = ""
    institution: str = ""
    risk_level: str = "medium"
    investment_date: date | None = None
    maturity_date: date | None = None
    units: float = Field(default=0, ge=0)
    status: str = "active"
    source: str = "manual"
    note: str = ""
    visibility: str = "family"


class AutoBudgetConfirm(BaseModel):
    month: str = Field(pattern=r"^\d{4}-\d{2}$")
    family_total: float = Field(gt=0)
    category_totals: dict[str, float] = {}
    member_totals: dict[str, float] = {}


class CreditCardCreate(BaseModel):
    card_name: str = Field(min_length=1, max_length=120)
    bank_name: str = ""
    last4: str = Field(default="", max_length=4)
    credit_limit: float = Field(ge=0)
    current_outstanding: float = Field(default=0, ge=0)
    billing_day: int = Field(ge=1, le=31)
    due_day: int = Field(ge=1, le=31)
    minimum_due: float = Field(default=0, ge=0)
    statement_due: float = Field(default=0, ge=0)
    payment_plan: str = "full"
    custom_planned_payment: float = Field(default=0, ge=0)
    visibility: str = "family"

class LoanCreate(BaseModel):
    loan_name: str = Field(min_length=1, max_length=120)
    lender: str = ""
    loan_type: str = "Other"
    outstanding_principal: float = Field(default=0, ge=0)
    emi_amount: float = Field(default=0, ge=0)
    interest_rate: float = Field(default=0, ge=0)
    remaining_months: int = Field(default=0, ge=0)
    emi_day: int = Field(ge=1, le=31)
    visibility: str = "family"

class BillCreate(BaseModel):
    title: str = Field(min_length=1, max_length=140)
    bill_type: str = "Other"
    amount: float = Field(gt=0)
    due_date: date
    frequency: str = "one_time"
    payment_mode: str = "Bank Debit"
    visibility: str = "family"


class ProfileUpdate(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    gender: str = ""
    dob: date | None = None
    relationship: str = "Family Member"
    occupation_type: str = ""
    occupation_detail: str = ""
    health_insurance_status: str = "Not specified"
    health_insurer: str = ""
    health_cover_amount: float = Field(default=0, ge=0)
    health_renewal_date: date | None = None
    photo_path: str = ""
    parent_user_id: int | None = None
    spouse_user_id: int | None = None

class FamilyDependentCreate(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    gender: str = ""
    dob: date | None = None
    relationship: str = "Family Member"
    occupation_type: str = ""
    occupation_detail: str = ""
    health_insurance_status: str = "Not specified"
    health_insurer: str = ""
    health_cover_amount: float = Field(default=0, ge=0)
    health_renewal_date: date | None = None
    parent_member_key: str = ""
    spouse_member_key: str = ""

class FamilyMemberLinkRequest(BaseModel):
    user_id: int

class FamilyMemberInviteRequest(BaseModel):
    email: EmailStr
    role: str = "member"

class FinancialAccountCreate(BaseModel):
    account_name: str = Field(min_length=1, max_length=120)
    institution: str = ""
    account_type: str = "Savings"
    last4: str = Field(default="", max_length=4)
    opening_balance: float = 0
    user_id: int | None = None

class StatementExpenseConfirm(BaseModel):
    category_id: int
    note: str = ""
    payment_mode: str | None = None
    apply_similar: bool = False
    same_amount_only: bool = True

class StatementIncomeConfirm(BaseModel):
    source_name: str = "Bank credit"
    income_type: str = "Other"
    note: str = ""
    apply_similar: bool = False
    same_amount_only: bool = True

class StatementLoanConfirm(BaseModel):
    loan_id: int | None = None
    loan_name: str = "Bank loan"
    lender: str = ""
    loan_type: str = "Other"
    apply_similar: bool = False
    same_amount_only: bool = True

class SmsCandidateImportItem(BaseModel):
    sms_date: datetime
    sender: str = ""
    direction: str
    amount: float
    merchant_hint: str = ""
    account_hint: str = ""
    reference_hint: str = ""

class SmsCandidateImportRequest(BaseModel):
    items: list[SmsCandidateImportItem]

class SmsCandidateClassify(BaseModel):
    classification: str
    category_id: int | None = None
    create_record: bool = True

class TransactionRuleUpsert(BaseModel):
    rule_type: str
    pattern: str
    account_scope: str = "personal"
    classification: str = ""
    category_id: int | None = None

class SavingsGoalCreate(BaseModel):
    title: str = Field(min_length=1,max_length=140)
    goal_type: str = "Other"
    target_amount: float = Field(gt=0)
    current_saved: float = Field(default=0,ge=0)
    target_date: date | None = None
    priority: str = "medium"
    note: str = ""
    user_id: int | None = None

class GoalContributionCreate(BaseModel):
    amount: float = Field(gt=0)
    contribution_date: date
    source: str = "Manual"
    note: str = ""

class SurplusGoalAllocationInput(BaseModel):
    goal_id: int
    amount: float = Field(default=0, ge=0)

class SurplusAllocationConfirm(BaseModel):
    month: str = Field(pattern=r"^\d{4}-\d{2}$")
    investments: float = Field(default=0, ge=0)
    goal_allocations: list[SurplusGoalAllocationInput] = Field(default_factory=list)
    status: str = "approved"
    note: str = ""

class TaxProfileUpsert(BaseModel):
    financial_year: str
    tax_regime: str = "new"
    tds_paid: float = Field(default=0, ge=0)
    advance_tax_paid: float = Field(default=0, ge=0)
    self_assessment_paid: float = Field(default=0, ge=0)
    manual_tax_reserve: float = Field(default=0, ge=0)
    tax_reserve_mode: str = "amount"
    tax_reserve_percent: float = Field(default=0, ge=0, le=100)
    taxpayer_type: str = "salary"
    note: str = ""

class TaxDeductionCreate(BaseModel):
    financial_year: str
    record_type: str = "deduction"
    category: str = Field(min_length=1,max_length=80)
    section_code: str = ""
    amount: float = Field(gt=0)
    record_date: date
    note: str = ""

class InvestmentExecutionCreate(BaseModel):
    investment_id: int
    amount: float = Field(gt=0)
    transaction_date: date
    goal_id: int | None = None
    surplus_plan_id: int | None = None
    note: str = ""

class InvestmentValueUpdate(BaseModel):
    current_value: float = Field(ge=0)

class GoalInvestmentLinkCreate(BaseModel):
    goal_id: int
    investment_id: int
    earmarked_principal: float = Field(gt=0)

class SimpleGoalAllocationRequest(BaseModel):
    month: str = Field(pattern=r"^\d{4}-\d{2}$")
    allocations: list[SurplusGoalAllocationInput] = Field(default_factory=list)

class SimpleInvestmentRow(BaseModel):
    head: str = Field(min_length=1, max_length=80)
    amount: float = Field(default=0, ge=0)

class SimpleInvestmentAllocationRequest(BaseModel):
    month: str = Field(pattern=r"^\d{4}-\d{2}$")
    rows: list[SimpleInvestmentRow] = Field(default_factory=list)
