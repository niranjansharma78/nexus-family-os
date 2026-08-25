from datetime import date, datetime
from sqlalchemy import Boolean, Date, DateTime, Float, ForeignKey, Integer, String, Text, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column, relationship
from .database import Base

class Family(Base):
    __tablename__ = "families"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    name: Mapped[str] = mapped_column(String(120), nullable=False)
    currency_code: Mapped[str] = mapped_column(String(10), default="INR")
    # Family-level commercial entitlement. One family subscription can unlock shared Plus/AI features.
    subscription_plan: Mapped[str] = mapped_column(String(20), default="free")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)

class User(Base):
    __tablename__ = "users"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    name: Mapped[str] = mapped_column(String(120), nullable=False)
    email: Mapped[str] = mapped_column(String(255), unique=True, index=True, nullable=False)
    # Supabase Auth UUID; nullable during v2.7 -> v2.8 migration.
    auth_user_id: Mapped[str | None] = mapped_column(String(36), unique=True, index=True, nullable=True)
    password_hash: Mapped[str] = mapped_column(String(255), nullable=False, default="")
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False)
    is_admin: Mapped[bool] = mapped_column(Boolean, default=True)
    role: Mapped[str] = mapped_column(String(30), default="admin")
    subscription_plan: Mapped[str] = mapped_column(String(20), default="free")
    profile_setup_completed: Mapped[bool] = mapped_column(Boolean, default=True)
    family = relationship("Family")

class FamilyInvitation(Base):
    __tablename__ = "family_invitations"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False)
    email: Mapped[str] = mapped_column(String(255), index=True, nullable=False)
    role: Mapped[str] = mapped_column(String(30), default="member")
    invite_code: Mapped[str] = mapped_column(String(20), unique=True, index=True, nullable=False)
    status: Mapped[str] = mapped_column(String(20), default="pending")
    created_by: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False)
    family_member_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)

class Category(Base):
    __tablename__ = "categories"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False)
    name: Mapped[str] = mapped_column(String(100), nullable=False)

class Expense(Base):
    __tablename__ = "expenses"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False)
    category_id: Mapped[int] = mapped_column(ForeignKey("categories.id"), nullable=False)
    amount: Mapped[float] = mapped_column(Float, nullable=False)
    expense_date: Mapped[date] = mapped_column(Date, default=date.today)
    payment_mode: Mapped[str] = mapped_column(String(50), default="UPI")
    note: Mapped[str] = mapped_column(String(500), default="")
    visibility: Mapped[str] = mapped_column(String(30), default="family")
    source: Mapped[str] = mapped_column(String(30), default="manual")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    category = relationship("Category")
    user = relationship("User")

class Budget(Base):
    __tablename__ = "budgets"
    __table_args__ = (UniqueConstraint("family_id", "month", "scope_type", "scope_id", name="uq_budget_scope"),)
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False)
    month: Mapped[str] = mapped_column(String(7), nullable=False)  # YYYY-MM
    scope_type: Mapped[str] = mapped_column(String(20), nullable=False, default="family")
    scope_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    scope_key: Mapped[str | None] = mapped_column(String(80), nullable=True)
    amount: Mapped[float] = mapped_column(Float, nullable=False)
    created_by: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow, onupdate=datetime.utcnow)


class Income(Base):
    __tablename__ = "incomes"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False)
    amount: Mapped[float] = mapped_column(Float, nullable=False)
    income_date: Mapped[date] = mapped_column(Date, default=date.today)
    source_name: Mapped[str] = mapped_column(String(120), nullable=False)
    income_type: Mapped[str] = mapped_column(String(50), default="Salary")
    payment_mode: Mapped[str] = mapped_column(String(50), default="Bank Transfer")
    note: Mapped[str] = mapped_column(String(500), default="")
    visibility: Mapped[str] = mapped_column(String(30), default="family")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    user = relationship("User")

class RecurringExpense(Base):
    __tablename__ = "recurring_expenses"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False)
    category_id: Mapped[int] = mapped_column(ForeignKey("categories.id"), nullable=False)
    title: Mapped[str] = mapped_column(String(120), nullable=False)
    amount: Mapped[float] = mapped_column(Float, nullable=False)
    frequency: Mapped[str] = mapped_column(String(30), default="monthly")
    due_day: Mapped[int] = mapped_column(Integer, default=1)
    payment_mode: Mapped[str] = mapped_column(String(50), default="UPI")
    visibility: Mapped[str] = mapped_column(String(30), default="family")
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    category = relationship("Category")
    user = relationship("User")


class RecurringPayment(Base):
    __tablename__ = "recurring_payments"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False)
    recurring_expense_id: Mapped[int] = mapped_column(ForeignKey("recurring_expenses.id"), nullable=False)
    expense_id: Mapped[int | None] = mapped_column(ForeignKey("expenses.id"), nullable=True)
    paid_by_user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False)
    month: Mapped[str] = mapped_column(String(7), nullable=False)
    paid_date: Mapped[date] = mapped_column(Date, default=date.today)
    paid_amount: Mapped[float] = mapped_column(Float, nullable=False)
    status: Mapped[str] = mapped_column(String(20), default="paid")
    source: Mapped[str] = mapped_column(String(30), default="manual")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)


class Investment(Base):
    __tablename__ = "investments"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False)
    asset_type: Mapped[str] = mapped_column(String(50), nullable=False)
    name: Mapped[str] = mapped_column(String(160), nullable=False)
    invested_amount: Mapped[float] = mapped_column(Float, nullable=False, default=0)
    current_value: Mapped[float] = mapped_column(Float, nullable=False, default=0)
    contribution_type: Mapped[str] = mapped_column(String(30), default="lumpsum")
    monthly_contribution: Mapped[float] = mapped_column(Float, default=0)
    account_ref: Mapped[str] = mapped_column(String(120), default="")
    institution: Mapped[str] = mapped_column(String(120), default="")
    risk_level: Mapped[str] = mapped_column(String(20), default="medium")
    investment_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    maturity_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    units: Mapped[float] = mapped_column(Float, default=0)
    status: Mapped[str] = mapped_column(String(20), default="active")
    source: Mapped[str] = mapped_column(String(30), default="manual")
    note: Mapped[str] = mapped_column(String(500), default="")
    visibility: Mapped[str] = mapped_column(String(30), default="family")
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    user = relationship("User")


class InvestmentTransaction(Base):
    __tablename__ = "investment_transactions"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False, index=True)
    investment_id: Mapped[int] = mapped_column(ForeignKey("investments.id"), nullable=False, index=True)
    transaction_type: Mapped[str] = mapped_column(String(30), default="contribution")
    amount: Mapped[float] = mapped_column(Float, nullable=False)
    transaction_date: Mapped[date] = mapped_column(Date, default=date.today)
    goal_id: Mapped[int | None] = mapped_column(ForeignKey("savings_goals.id"), nullable=True, index=True)
    surplus_plan_id: Mapped[int | None] = mapped_column(ForeignKey("surplus_allocation_plans.id"), nullable=True, index=True)
    note: Mapped[str] = mapped_column(String(300), default="")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    investment = relationship("Investment")
    goal = relationship("SavingsGoal")
    user = relationship("User")

class GoalInvestmentLink(Base):
    __tablename__ = "goal_investment_links"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    goal_id: Mapped[int] = mapped_column(ForeignKey("savings_goals.id"), nullable=False, index=True)
    investment_id: Mapped[int] = mapped_column(ForeignKey("investments.id"), nullable=False, index=True)
    earmarked_principal: Mapped[float] = mapped_column(Float, default=0)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    goal = relationship("SavingsGoal")
    investment = relationship("Investment")

class CreditCardAccount(Base):
    __tablename__ = "credit_cards"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False)
    card_name: Mapped[str] = mapped_column(String(120), nullable=False)
    bank_name: Mapped[str] = mapped_column(String(120), default="")
    last4: Mapped[str] = mapped_column(String(4), default="")
    credit_limit: Mapped[float] = mapped_column(Float, default=0)
    current_outstanding: Mapped[float] = mapped_column(Float, default=0)
    billing_day: Mapped[int] = mapped_column(Integer, default=1)
    due_day: Mapped[int] = mapped_column(Integer, default=20)
    minimum_due: Mapped[float] = mapped_column(Float, default=0)
    statement_due: Mapped[float] = mapped_column(Float, default=0)
    payment_plan: Mapped[str] = mapped_column(String(30), default="full")
    custom_planned_payment: Mapped[float] = mapped_column(Float, default=0)
    visibility: Mapped[str] = mapped_column(String(30), default="family")
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    user = relationship("User")

class LoanAccount(Base):
    __tablename__ = "loan_accounts"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False)
    loan_name: Mapped[str] = mapped_column(String(120), nullable=False)
    lender: Mapped[str] = mapped_column(String(120), default="")
    loan_type: Mapped[str] = mapped_column(String(50), default="Other")
    outstanding_principal: Mapped[float] = mapped_column(Float, default=0)
    emi_amount: Mapped[float] = mapped_column(Float, default=0)
    interest_rate: Mapped[float] = mapped_column(Float, default=0)
    remaining_months: Mapped[int] = mapped_column(Integer, default=0)
    emi_day: Mapped[int] = mapped_column(Integer, default=1)
    visibility: Mapped[str] = mapped_column(String(30), default="family")
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    user = relationship("User")

class FinancialBill(Base):
    __tablename__ = "financial_bills"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False)
    title: Mapped[str] = mapped_column(String(140), nullable=False)
    bill_type: Mapped[str] = mapped_column(String(50), default="Other")
    amount: Mapped[float] = mapped_column(Float, nullable=False)
    due_date: Mapped[date] = mapped_column(Date, nullable=False)
    frequency: Mapped[str] = mapped_column(String(30), default="one_time")
    payment_mode: Mapped[str] = mapped_column(String(50), default="Bank Debit")
    status: Mapped[str] = mapped_column(String(20), default="pending")
    visibility: Mapped[str] = mapped_column(String(30), default="family")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    user = relationship("User")


class UserProfile(Base):
    __tablename__ = "user_profiles"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), unique=True, nullable=False)
    gender: Mapped[str] = mapped_column(String(30), default="")
    dob: Mapped[date | None] = mapped_column(Date, nullable=True)
    family_relationship: Mapped[str] = mapped_column("relationship", String(50), default="Family Member")
    occupation_type: Mapped[str] = mapped_column(String(50), default="")
    occupation_detail: Mapped[str] = mapped_column(String(140), default="")
    health_insurance_status: Mapped[str] = mapped_column(String(30), default="Not specified")
    health_insurer: Mapped[str] = mapped_column(String(120), default="")
    health_cover_amount: Mapped[float] = mapped_column(Float, default=0)
    health_renewal_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    photo_path: Mapped[str] = mapped_column(String(255), default="")
    parent_user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    spouse_user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    user = relationship("User", foreign_keys=[user_id])

class FamilyDependent(Base):
    __tablename__ = "family_dependents"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    name: Mapped[str] = mapped_column(String(120), nullable=False)
    gender: Mapped[str] = mapped_column(String(30), default="")
    dob: Mapped[date | None] = mapped_column(Date, nullable=True)
    family_relationship: Mapped[str] = mapped_column("relationship", String(50), default="Family Member")
    occupation_type: Mapped[str] = mapped_column(String(50), default="")
    occupation_detail: Mapped[str] = mapped_column(String(140), default="")
    health_insurance_status: Mapped[str] = mapped_column(String(30), default="Not specified")
    health_insurer: Mapped[str] = mapped_column(String(120), default="")
    health_cover_amount: Mapped[float] = mapped_column(Float, default=0)
    health_renewal_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    parent_member_key: Mapped[str] = mapped_column(String(40), default="")
    spouse_member_key: Mapped[str] = mapped_column(String(40), default="")
    linked_user_id: Mapped[int | None] = mapped_column(ForeignKey("users.id"), nullable=True, unique=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)

class FamilyMemberState(Base):
    __tablename__ = "family_member_states"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False, unique=True)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    removed_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)

class FinancialAccount(Base):
    __tablename__ = "financial_accounts"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False, index=True)
    account_name: Mapped[str] = mapped_column(String(120), nullable=False)
    institution: Mapped[str] = mapped_column(String(120), default="")
    account_type: Mapped[str] = mapped_column(String(40), default="Savings")
    last4: Mapped[str] = mapped_column(String(4), default="")
    opening_balance: Mapped[float] = mapped_column(Float, default=0)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    user = relationship("User")

class StatementImportBatch(Base):
    __tablename__ = "statement_import_batches"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    account_id: Mapped[int] = mapped_column(ForeignKey("financial_accounts.id"), nullable=False, index=True)
    uploaded_by_user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False)
    file_name: Mapped[str] = mapped_column(String(240), default="")
    row_count: Mapped[int] = mapped_column(Integer, default=0)
    imported_count: Mapped[int] = mapped_column(Integer, default=0)
    duplicate_count: Mapped[int] = mapped_column(Integer, default=0)
    matched_count: Mapped[int] = mapped_column(Integer, default=0)
    status: Mapped[str] = mapped_column(String(30), default="completed")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    account = relationship("FinancialAccount")


class StatementTransaction(Base):
    __tablename__ = "statement_transactions"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    account_id: Mapped[int] = mapped_column(ForeignKey("financial_accounts.id"), nullable=False, index=True)
    import_batch_id: Mapped[int] = mapped_column(ForeignKey("statement_import_batches.id"), nullable=False, index=True)
    txn_date: Mapped[date] = mapped_column(Date, nullable=False, index=True)
    description: Mapped[str] = mapped_column(String(500), default="")
    reference: Mapped[str] = mapped_column(String(160), default="")
    debit: Mapped[float] = mapped_column(Float, default=0)
    credit: Mapped[float] = mapped_column(Float, default=0)
    balance: Mapped[float | None] = mapped_column(Float, nullable=True)
    dedupe_key: Mapped[str] = mapped_column(String(64), nullable=False, unique=True, index=True)
    status: Mapped[str] = mapped_column(String(40), default="unmatched", index=True)
    matched_expense_id: Mapped[int | None] = mapped_column(ForeignKey("expenses.id"), nullable=True)
    matched_income_id: Mapped[int | None] = mapped_column(ForeignKey("incomes.id"), nullable=True)
    counterparty_account_id: Mapped[int | None] = mapped_column(ForeignKey("financial_accounts.id"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    account = relationship("FinancialAccount", foreign_keys=[account_id])

class SmsTransactionCandidate(Base):
    __tablename__ = "sms_transaction_candidates"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False, index=True)
    sms_date: Mapped[datetime] = mapped_column(DateTime, nullable=False, index=True)
    sender: Mapped[str] = mapped_column(String(80), default="")
    direction: Mapped[str] = mapped_column(String(12), nullable=False)  # debit / credit
    amount: Mapped[float] = mapped_column(Float, nullable=False)
    merchant_hint: Mapped[str] = mapped_column(String(160), default="")
    account_hint: Mapped[str] = mapped_column(String(40), default="")
    reference_hint: Mapped[str] = mapped_column(String(100), default="")
    classification: Mapped[str] = mapped_column(String(30), default="unknown")
    confidence: Mapped[float] = mapped_column(Float, default=0)
    status: Mapped[str] = mapped_column(String(30), default="needs_review", index=True)
    dedupe_key: Mapped[str] = mapped_column(String(64), unique=True, nullable=False, index=True)
    linked_expense_id: Mapped[int | None] = mapped_column(ForeignKey("expenses.id"), nullable=True)
    linked_income_id: Mapped[int | None] = mapped_column(ForeignKey("incomes.id"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)

class TransactionLearningRule(Base):
    __tablename__ = "transaction_learning_rules"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False, index=True)
    rule_type: Mapped[str] = mapped_column(String(30), nullable=False, index=True)  # account / merchant
    pattern: Mapped[str] = mapped_column(String(180), nullable=False, index=True)
    account_scope: Mapped[str] = mapped_column(String(20), default="personal")      # personal/business/own_transfer
    classification: Mapped[str] = mapped_column(String(30), default="")
    category_id: Mapped[int | None] = mapped_column(ForeignKey("categories.id"), nullable=True)
    confirmations: Mapped[int] = mapped_column(Integer, default=1)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow, onupdate=datetime.utcnow)

class SavingsGoal(Base):
    __tablename__ = "savings_goals"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False, index=True)
    title: Mapped[str] = mapped_column(String(140), nullable=False)
    goal_type: Mapped[str] = mapped_column(String(50), default="Other")
    target_amount: Mapped[float] = mapped_column(Float, nullable=False)
    current_saved: Mapped[float] = mapped_column(Float, default=0)
    target_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    priority: Mapped[str] = mapped_column(String(20), default="medium")
    note: Mapped[str] = mapped_column(String(500), default="")
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    user = relationship("User")

class GoalContribution(Base):
    __tablename__ = "goal_contributions"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    goal_id: Mapped[int] = mapped_column(ForeignKey("savings_goals.id"), nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False, index=True)
    amount: Mapped[float] = mapped_column(Float, nullable=False)
    contribution_date: Mapped[date] = mapped_column(Date, nullable=False, index=True)
    source: Mapped[str] = mapped_column(String(80), default="Manual")
    note: Mapped[str] = mapped_column(String(300), default="")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    goal = relationship("SavingsGoal")
    user = relationship("User")

class SurplusAllocationPlan(Base):
    __tablename__ = "surplus_allocation_plans"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    month: Mapped[str] = mapped_column(String(7), nullable=False, index=True)
    safe_to_allocate: Mapped[float] = mapped_column(Float, default=0)
    cash_buffer: Mapped[float] = mapped_column(Float, default=0)
    emergency_fund: Mapped[float] = mapped_column(Float, default=0)
    goals: Mapped[float] = mapped_column(Float, default=0)
    investments: Mapped[float] = mapped_column(Float, default=0)
    status: Mapped[str] = mapped_column(String(20), default="approved")
    note: Mapped[str] = mapped_column(Text, default="")
    created_by: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    user = relationship("User")

class SurplusGoalAllocation(Base):
    __tablename__ = "surplus_goal_allocations"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    plan_id: Mapped[int] = mapped_column(ForeignKey("surplus_allocation_plans.id"), nullable=False, index=True)
    goal_id: Mapped[int] = mapped_column(ForeignKey("savings_goals.id"), nullable=False, index=True)
    amount: Mapped[float] = mapped_column(Float, default=0)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    goal = relationship("SavingsGoal")

class TaxProfile(Base):
    __tablename__ = "tax_profiles"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False, index=True)
    financial_year: Mapped[str] = mapped_column(String(9), nullable=False, index=True)
    tax_regime: Mapped[str] = mapped_column(String(30), default="new")
    tds_paid: Mapped[float] = mapped_column(Float, default=0)
    advance_tax_paid: Mapped[float] = mapped_column(Float, default=0)
    self_assessment_paid: Mapped[float] = mapped_column(Float, default=0)
    manual_tax_reserve: Mapped[float] = mapped_column(Float, default=0)
    tax_reserve_mode: Mapped[str] = mapped_column(String(20), default="amount")
    tax_reserve_percent: Mapped[float] = mapped_column(Float, default=0)
    taxpayer_type: Mapped[str] = mapped_column(String(30), default="salary")
    note: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    user = relationship("User")

class TaxDeductionRecord(Base):
    __tablename__ = "tax_deduction_records"
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"), nullable=False, index=True)
    financial_year: Mapped[str] = mapped_column(String(9), nullable=False, index=True)
    record_type: Mapped[str] = mapped_column(String(30), default="deduction")
    category: Mapped[str] = mapped_column(String(80), nullable=False)
    section_code: Mapped[str] = mapped_column(String(30), default="")
    amount: Mapped[float] = mapped_column(Float, nullable=False)
    record_date: Mapped[date] = mapped_column(Date, default=date.today)
    note: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow)
    user = relationship("User")
