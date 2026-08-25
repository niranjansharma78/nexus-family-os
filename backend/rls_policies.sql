-- Nexus Family OS v2.8 Row Level Security
-- Run in Supabase SQL Editor AFTER migrate_auth_security.py.
-- FastAPI's trusted PostgreSQL connection remains server-side.
-- Browser/mobile Data API access is restricted to the authenticated user's family.

create or replace function public.nexus_current_family_id()
returns bigint
language sql
stable
security definer
set search_path = public
as $$
  select family_id
  from public.users
  where auth_user_id = auth.uid()::text
  limit 1
$$;

revoke all on function public.nexus_current_family_id() from public;
grant execute on function public.nexus_current_family_id() to authenticated;

alter table public.users enable row level security;
drop policy if exists nexus_users_self on public.users;
create policy nexus_users_self on public.users
for select to authenticated
using (auth_user_id = auth.uid()::text);

alter table public.families enable row level security;
drop policy if exists nexus_family_member_read on public.families;
create policy nexus_family_member_read on public.families
for select to authenticated
using (id = public.nexus_current_family_id());


alter table public.budgets enable row level security;
drop policy if exists nexus_budgets_family_select on public.budgets;
create policy nexus_budgets_family_select on public.budgets
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_budgets_family_insert on public.budgets;
create policy nexus_budgets_family_insert on public.budgets
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_budgets_family_update on public.budgets;
create policy nexus_budgets_family_update on public.budgets
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_budgets_family_delete on public.budgets;
create policy nexus_budgets_family_delete on public.budgets
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.categories enable row level security;
drop policy if exists nexus_categories_family_select on public.categories;
create policy nexus_categories_family_select on public.categories
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_categories_family_insert on public.categories;
create policy nexus_categories_family_insert on public.categories
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_categories_family_update on public.categories;
create policy nexus_categories_family_update on public.categories
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_categories_family_delete on public.categories;
create policy nexus_categories_family_delete on public.categories
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.credit_cards enable row level security;
drop policy if exists nexus_credit_cards_family_select on public.credit_cards;
create policy nexus_credit_cards_family_select on public.credit_cards
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_credit_cards_family_insert on public.credit_cards;
create policy nexus_credit_cards_family_insert on public.credit_cards
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_credit_cards_family_update on public.credit_cards;
create policy nexus_credit_cards_family_update on public.credit_cards
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_credit_cards_family_delete on public.credit_cards;
create policy nexus_credit_cards_family_delete on public.credit_cards
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.expenses enable row level security;
drop policy if exists nexus_expenses_family_select on public.expenses;
create policy nexus_expenses_family_select on public.expenses
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_expenses_family_insert on public.expenses;
create policy nexus_expenses_family_insert on public.expenses
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_expenses_family_update on public.expenses;
create policy nexus_expenses_family_update on public.expenses
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_expenses_family_delete on public.expenses;
create policy nexus_expenses_family_delete on public.expenses
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.family_dependents enable row level security;
drop policy if exists nexus_family_dependents_family_select on public.family_dependents;
create policy nexus_family_dependents_family_select on public.family_dependents
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_family_dependents_family_insert on public.family_dependents;
create policy nexus_family_dependents_family_insert on public.family_dependents
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_family_dependents_family_update on public.family_dependents;
create policy nexus_family_dependents_family_update on public.family_dependents
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_family_dependents_family_delete on public.family_dependents;
create policy nexus_family_dependents_family_delete on public.family_dependents
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.family_invitations enable row level security;
drop policy if exists nexus_family_invitations_family_select on public.family_invitations;
create policy nexus_family_invitations_family_select on public.family_invitations
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_family_invitations_family_insert on public.family_invitations;
create policy nexus_family_invitations_family_insert on public.family_invitations
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_family_invitations_family_update on public.family_invitations;
create policy nexus_family_invitations_family_update on public.family_invitations
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_family_invitations_family_delete on public.family_invitations;
create policy nexus_family_invitations_family_delete on public.family_invitations
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.family_member_states enable row level security;
drop policy if exists nexus_family_member_states_family_select on public.family_member_states;
create policy nexus_family_member_states_family_select on public.family_member_states
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_family_member_states_family_insert on public.family_member_states;
create policy nexus_family_member_states_family_insert on public.family_member_states
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_family_member_states_family_update on public.family_member_states;
create policy nexus_family_member_states_family_update on public.family_member_states
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_family_member_states_family_delete on public.family_member_states;
create policy nexus_family_member_states_family_delete on public.family_member_states
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.financial_accounts enable row level security;
drop policy if exists nexus_financial_accounts_family_select on public.financial_accounts;
create policy nexus_financial_accounts_family_select on public.financial_accounts
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_financial_accounts_family_insert on public.financial_accounts;
create policy nexus_financial_accounts_family_insert on public.financial_accounts
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_financial_accounts_family_update on public.financial_accounts;
create policy nexus_financial_accounts_family_update on public.financial_accounts
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_financial_accounts_family_delete on public.financial_accounts;
create policy nexus_financial_accounts_family_delete on public.financial_accounts
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.financial_bills enable row level security;
drop policy if exists nexus_financial_bills_family_select on public.financial_bills;
create policy nexus_financial_bills_family_select on public.financial_bills
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_financial_bills_family_insert on public.financial_bills;
create policy nexus_financial_bills_family_insert on public.financial_bills
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_financial_bills_family_update on public.financial_bills;
create policy nexus_financial_bills_family_update on public.financial_bills
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_financial_bills_family_delete on public.financial_bills;
create policy nexus_financial_bills_family_delete on public.financial_bills
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.goal_contributions enable row level security;
drop policy if exists nexus_goal_contributions_family_select on public.goal_contributions;
create policy nexus_goal_contributions_family_select on public.goal_contributions
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_goal_contributions_family_insert on public.goal_contributions;
create policy nexus_goal_contributions_family_insert on public.goal_contributions
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_goal_contributions_family_update on public.goal_contributions;
create policy nexus_goal_contributions_family_update on public.goal_contributions
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_goal_contributions_family_delete on public.goal_contributions;
create policy nexus_goal_contributions_family_delete on public.goal_contributions
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.goal_investment_links enable row level security;
drop policy if exists nexus_goal_investment_links_family_select on public.goal_investment_links;
create policy nexus_goal_investment_links_family_select on public.goal_investment_links
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_goal_investment_links_family_insert on public.goal_investment_links;
create policy nexus_goal_investment_links_family_insert on public.goal_investment_links
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_goal_investment_links_family_update on public.goal_investment_links;
create policy nexus_goal_investment_links_family_update on public.goal_investment_links
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_goal_investment_links_family_delete on public.goal_investment_links;
create policy nexus_goal_investment_links_family_delete on public.goal_investment_links
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.incomes enable row level security;
drop policy if exists nexus_incomes_family_select on public.incomes;
create policy nexus_incomes_family_select on public.incomes
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_incomes_family_insert on public.incomes;
create policy nexus_incomes_family_insert on public.incomes
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_incomes_family_update on public.incomes;
create policy nexus_incomes_family_update on public.incomes
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_incomes_family_delete on public.incomes;
create policy nexus_incomes_family_delete on public.incomes
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.investment_transactions enable row level security;
drop policy if exists nexus_investment_transactions_family_select on public.investment_transactions;
create policy nexus_investment_transactions_family_select on public.investment_transactions
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_investment_transactions_family_insert on public.investment_transactions;
create policy nexus_investment_transactions_family_insert on public.investment_transactions
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_investment_transactions_family_update on public.investment_transactions;
create policy nexus_investment_transactions_family_update on public.investment_transactions
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_investment_transactions_family_delete on public.investment_transactions;
create policy nexus_investment_transactions_family_delete on public.investment_transactions
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.investments enable row level security;
drop policy if exists nexus_investments_family_select on public.investments;
create policy nexus_investments_family_select on public.investments
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_investments_family_insert on public.investments;
create policy nexus_investments_family_insert on public.investments
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_investments_family_update on public.investments;
create policy nexus_investments_family_update on public.investments
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_investments_family_delete on public.investments;
create policy nexus_investments_family_delete on public.investments
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.loan_accounts enable row level security;
drop policy if exists nexus_loan_accounts_family_select on public.loan_accounts;
create policy nexus_loan_accounts_family_select on public.loan_accounts
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_loan_accounts_family_insert on public.loan_accounts;
create policy nexus_loan_accounts_family_insert on public.loan_accounts
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_loan_accounts_family_update on public.loan_accounts;
create policy nexus_loan_accounts_family_update on public.loan_accounts
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_loan_accounts_family_delete on public.loan_accounts;
create policy nexus_loan_accounts_family_delete on public.loan_accounts
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.recurring_expenses enable row level security;
drop policy if exists nexus_recurring_expenses_family_select on public.recurring_expenses;
create policy nexus_recurring_expenses_family_select on public.recurring_expenses
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_recurring_expenses_family_insert on public.recurring_expenses;
create policy nexus_recurring_expenses_family_insert on public.recurring_expenses
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_recurring_expenses_family_update on public.recurring_expenses;
create policy nexus_recurring_expenses_family_update on public.recurring_expenses
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_recurring_expenses_family_delete on public.recurring_expenses;
create policy nexus_recurring_expenses_family_delete on public.recurring_expenses
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.recurring_payments enable row level security;
drop policy if exists nexus_recurring_payments_family_select on public.recurring_payments;
create policy nexus_recurring_payments_family_select on public.recurring_payments
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_recurring_payments_family_insert on public.recurring_payments;
create policy nexus_recurring_payments_family_insert on public.recurring_payments
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_recurring_payments_family_update on public.recurring_payments;
create policy nexus_recurring_payments_family_update on public.recurring_payments
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_recurring_payments_family_delete on public.recurring_payments;
create policy nexus_recurring_payments_family_delete on public.recurring_payments
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.savings_goals enable row level security;
drop policy if exists nexus_savings_goals_family_select on public.savings_goals;
create policy nexus_savings_goals_family_select on public.savings_goals
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_savings_goals_family_insert on public.savings_goals;
create policy nexus_savings_goals_family_insert on public.savings_goals
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_savings_goals_family_update on public.savings_goals;
create policy nexus_savings_goals_family_update on public.savings_goals
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_savings_goals_family_delete on public.savings_goals;
create policy nexus_savings_goals_family_delete on public.savings_goals
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.sms_transaction_candidates enable row level security;
drop policy if exists nexus_sms_transaction_candidates_family_select on public.sms_transaction_candidates;
create policy nexus_sms_transaction_candidates_family_select on public.sms_transaction_candidates
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_sms_transaction_candidates_family_insert on public.sms_transaction_candidates;
create policy nexus_sms_transaction_candidates_family_insert on public.sms_transaction_candidates
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_sms_transaction_candidates_family_update on public.sms_transaction_candidates;
create policy nexus_sms_transaction_candidates_family_update on public.sms_transaction_candidates
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_sms_transaction_candidates_family_delete on public.sms_transaction_candidates;
create policy nexus_sms_transaction_candidates_family_delete on public.sms_transaction_candidates
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.statement_import_batches enable row level security;
drop policy if exists nexus_statement_import_batches_family_select on public.statement_import_batches;
create policy nexus_statement_import_batches_family_select on public.statement_import_batches
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_statement_import_batches_family_insert on public.statement_import_batches;
create policy nexus_statement_import_batches_family_insert on public.statement_import_batches
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_statement_import_batches_family_update on public.statement_import_batches;
create policy nexus_statement_import_batches_family_update on public.statement_import_batches
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_statement_import_batches_family_delete on public.statement_import_batches;
create policy nexus_statement_import_batches_family_delete on public.statement_import_batches
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.statement_transactions enable row level security;
drop policy if exists nexus_statement_transactions_family_select on public.statement_transactions;
create policy nexus_statement_transactions_family_select on public.statement_transactions
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_statement_transactions_family_insert on public.statement_transactions;
create policy nexus_statement_transactions_family_insert on public.statement_transactions
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_statement_transactions_family_update on public.statement_transactions;
create policy nexus_statement_transactions_family_update on public.statement_transactions
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_statement_transactions_family_delete on public.statement_transactions;
create policy nexus_statement_transactions_family_delete on public.statement_transactions
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.surplus_allocation_plans enable row level security;
drop policy if exists nexus_surplus_allocation_plans_family_select on public.surplus_allocation_plans;
create policy nexus_surplus_allocation_plans_family_select on public.surplus_allocation_plans
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_surplus_allocation_plans_family_insert on public.surplus_allocation_plans;
create policy nexus_surplus_allocation_plans_family_insert on public.surplus_allocation_plans
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_surplus_allocation_plans_family_update on public.surplus_allocation_plans;
create policy nexus_surplus_allocation_plans_family_update on public.surplus_allocation_plans
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_surplus_allocation_plans_family_delete on public.surplus_allocation_plans;
create policy nexus_surplus_allocation_plans_family_delete on public.surplus_allocation_plans
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.surplus_goal_allocations enable row level security;
drop policy if exists nexus_surplus_goal_allocations_family_select on public.surplus_goal_allocations;
create policy nexus_surplus_goal_allocations_family_select on public.surplus_goal_allocations
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_surplus_goal_allocations_family_insert on public.surplus_goal_allocations;
create policy nexus_surplus_goal_allocations_family_insert on public.surplus_goal_allocations
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_surplus_goal_allocations_family_update on public.surplus_goal_allocations;
create policy nexus_surplus_goal_allocations_family_update on public.surplus_goal_allocations
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_surplus_goal_allocations_family_delete on public.surplus_goal_allocations;
create policy nexus_surplus_goal_allocations_family_delete on public.surplus_goal_allocations
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.tax_deduction_records enable row level security;
drop policy if exists nexus_tax_deduction_records_family_select on public.tax_deduction_records;
create policy nexus_tax_deduction_records_family_select on public.tax_deduction_records
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_tax_deduction_records_family_insert on public.tax_deduction_records;
create policy nexus_tax_deduction_records_family_insert on public.tax_deduction_records
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_tax_deduction_records_family_update on public.tax_deduction_records;
create policy nexus_tax_deduction_records_family_update on public.tax_deduction_records
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_tax_deduction_records_family_delete on public.tax_deduction_records;
create policy nexus_tax_deduction_records_family_delete on public.tax_deduction_records
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.tax_profiles enable row level security;
drop policy if exists nexus_tax_profiles_family_select on public.tax_profiles;
create policy nexus_tax_profiles_family_select on public.tax_profiles
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_tax_profiles_family_insert on public.tax_profiles;
create policy nexus_tax_profiles_family_insert on public.tax_profiles
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_tax_profiles_family_update on public.tax_profiles;
create policy nexus_tax_profiles_family_update on public.tax_profiles
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_tax_profiles_family_delete on public.tax_profiles;
create policy nexus_tax_profiles_family_delete on public.tax_profiles
for delete to authenticated
using (family_id = public.nexus_current_family_id());


alter table public.transaction_learning_rules enable row level security;
drop policy if exists nexus_transaction_learning_rules_family_select on public.transaction_learning_rules;
create policy nexus_transaction_learning_rules_family_select on public.transaction_learning_rules
for select to authenticated
using (family_id = public.nexus_current_family_id());

drop policy if exists nexus_transaction_learning_rules_family_insert on public.transaction_learning_rules;
create policy nexus_transaction_learning_rules_family_insert on public.transaction_learning_rules
for insert to authenticated
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_transaction_learning_rules_family_update on public.transaction_learning_rules;
create policy nexus_transaction_learning_rules_family_update on public.transaction_learning_rules
for update to authenticated
using (family_id = public.nexus_current_family_id())
with check (family_id = public.nexus_current_family_id());

drop policy if exists nexus_transaction_learning_rules_family_delete on public.transaction_learning_rules;
create policy nexus_transaction_learning_rules_family_delete on public.transaction_learning_rules
for delete to authenticated
using (family_id = public.nexus_current_family_id());


-- Tables without family_id: enable RLS with no client policies (server only).

alter table public.user_profiles enable row level security;
