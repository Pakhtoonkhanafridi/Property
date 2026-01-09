create extension if not exists pgcrypto;

do $$
begin
  create type public.app_role as enum ('admin', 'product_owner', 'seller', 'buyer', 'investor', 'labour');
exception
  when duplicate_object then null;
end
$$;

alter type public.app_role add value if not exists 'product_owner';

do $$
begin
  create type public.property_status as enum ('acquired', 'renovating', 'for_sale', 'sold', 'closed');
exception
  when duplicate_object then null;
end
$$;

do $$
begin
  create type public.renovation_task_status as enum ('todo', 'in_progress', 'done', 'canceled');
exception
  when duplicate_object then null;
end
$$;

do $$
begin
  create type public.cost_category as enum ('purchase_fee', 'renovation', 'holding', 'selling_cost');
exception
  when duplicate_object then null;
end
$$;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  phone text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.user_roles (
  user_id uuid not null references auth.users(id) on delete cascade,
  role public.app_role not null,
  created_at timestamptz not null default now(),
  primary key (user_id, role)
);

create or replace function public.set_updated_at()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.user_roles ur
    where ur.user_id = auth.uid()
      and ur.role = 'admin'
  );
$$;

create or replace function public.is_product_owner()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.user_roles ur
    where ur.user_id = auth.uid()
      and ur.role = 'product_owner'
  );
$$;

create table if not exists public.properties (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  address text,
  status public.property_status not null default 'acquired',
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

drop trigger if exists set_properties_updated_at on public.properties;
create trigger set_properties_updated_at
before update on public.properties
for each row execute procedure public.set_updated_at();

create table if not exists public.property_acquisitions (
  property_id uuid primary key references public.properties(id) on delete cascade,
  seller_id uuid references auth.users(id) on delete set null,
  purchase_price numeric(14,2) not null check (purchase_price >= 0),
  purchase_date date,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

drop trigger if exists set_property_acquisitions_updated_at on public.property_acquisitions;
create trigger set_property_acquisitions_updated_at
before update on public.property_acquisitions
for each row execute procedure public.set_updated_at();

create table if not exists public.property_sales (
  property_id uuid primary key references public.properties(id) on delete cascade,
  buyer_id uuid references auth.users(id) on delete set null,
  sale_price numeric(14,2) not null check (sale_price >= 0),
  selling_fees numeric(14,2) not null default 0 check (selling_fees >= 0),
  sale_date date,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

drop trigger if exists set_property_sales_updated_at on public.property_sales;
create trigger set_property_sales_updated_at
before update on public.property_sales
for each row execute procedure public.set_updated_at();

create table if not exists public.renovation_tasks (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete cascade,
  title text not null,
  description text,
  status public.renovation_task_status not null default 'todo',
  assigned_to uuid references auth.users(id) on delete set null,
  estimated_cost numeric(14,2) check (estimated_cost is null or estimated_cost >= 0),
  start_date date,
  end_date date,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

drop trigger if exists set_renovation_tasks_updated_at on public.renovation_tasks;
create trigger set_renovation_tasks_updated_at
before update on public.renovation_tasks
for each row execute procedure public.set_updated_at();

create index if not exists renovation_tasks_property_id_idx on public.renovation_tasks(property_id);
create index if not exists renovation_tasks_assigned_to_idx on public.renovation_tasks(assigned_to);

create table if not exists public.labour_entries (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.renovation_tasks(id) on delete cascade,
  property_id uuid not null references public.properties(id) on delete cascade,
  labour_id uuid not null references auth.users(id) on delete cascade,
  hours numeric(10,2) check (hours is null or hours >= 0),
  rate numeric(14,2) check (rate is null or rate >= 0),
  amount numeric(14,2) not null check (amount >= 0),
  work_date date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null
);

drop trigger if exists set_labour_entries_updated_at on public.labour_entries;
create trigger set_labour_entries_updated_at
before update on public.labour_entries
for each row execute procedure public.set_updated_at();

create index if not exists labour_entries_property_id_idx on public.labour_entries(property_id);
create index if not exists labour_entries_labour_id_idx on public.labour_entries(labour_id);

create table if not exists public.property_costs (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete cascade,
  category public.cost_category not null,
  amount numeric(14,2) not null check (amount >= 0),
  cost_date date,
  task_id uuid references public.renovation_tasks(id) on delete set null,
  labour_id uuid references auth.users(id) on delete set null,
  labour_entry_id uuid references public.labour_entries(id) on delete cascade,
  receipt_path text,
  note text,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.property_costs
  add column if not exists labour_entry_id uuid references public.labour_entries(id) on delete cascade;

create unique index if not exists property_costs_labour_entry_id_uq
  on public.property_costs(labour_entry_id)
  where labour_entry_id is not null;

drop trigger if exists set_property_costs_updated_at on public.property_costs;
create trigger set_property_costs_updated_at
before update on public.property_costs
for each row execute procedure public.set_updated_at();

create or replace function public.sync_labour_entry_cost()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if (tg_op = 'INSERT') then
    insert into public.property_costs (
      property_id,
      category,
      amount,
      cost_date,
      task_id,
      labour_id,
      labour_entry_id,
      note,
      created_by
    ) values (
      new.property_id,
      'renovation',
      new.amount,
      new.work_date,
      new.task_id,
      new.labour_id,
      new.id,
      'Labour entry',
      new.created_by
    )
    on conflict (labour_entry_id) do update set
      property_id = excluded.property_id,
      category = excluded.category,
      amount = excluded.amount,
      cost_date = excluded.cost_date,
      task_id = excluded.task_id,
      labour_id = excluded.labour_id,
      note = excluded.note,
      updated_at = now();
    return new;
  elsif (tg_op = 'UPDATE') then
    update public.property_costs
       set property_id = new.property_id,
           category = 'renovation',
           amount = new.amount,
           cost_date = new.work_date,
           task_id = new.task_id,
           labour_id = new.labour_id,
           updated_at = now()
     where labour_entry_id = new.id;
    return new;
  elsif (tg_op = 'DELETE') then
    delete from public.property_costs where labour_entry_id = old.id;
    return old;
  end if;

  return null;
end;
$$;

drop trigger if exists labour_entries_sync_cost on public.labour_entries;
create trigger labour_entries_sync_cost
after insert or update or delete on public.labour_entries
for each row execute procedure public.sync_labour_entry_cost();

create index if not exists property_costs_property_id_idx on public.property_costs(property_id);
create index if not exists property_costs_category_idx on public.property_costs(category);

create table if not exists public.investments (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null references public.properties(id) on delete cascade,
  investor_id uuid not null references auth.users(id) on delete cascade,
  amount numeric(14,2) not null check (amount > 0),
  invested_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null
);

create index if not exists investments_property_id_idx on public.investments(property_id);
create index if not exists investments_investor_id_idx on public.investments(investor_id);

create table if not exists public.property_closings (
  id uuid primary key default gen_random_uuid(),
  property_id uuid not null unique references public.properties(id) on delete cascade,
  tc numeric(14,2) not null,
  nsp numeric(14,2) not null,
  pl numeric(14,2) not null,
  commission_rate numeric(8,6) not null default 0 check (commission_rate >= 0),
  commission_amount numeric(14,2) not null default 0,
  closed_by uuid references auth.users(id) on delete set null,
  closed_at timestamptz not null default now()
);

create index if not exists property_closings_property_id_idx on public.property_closings(property_id);

create table if not exists public.payouts (
  id uuid primary key default gen_random_uuid(),
  closing_id uuid not null references public.property_closings(id) on delete cascade,
  investor_id uuid not null references auth.users(id) on delete cascade,
  invested_amount numeric(14,2) not null,
  profit_loss_amount numeric(14,2) not null,
  payout_amount numeric(14,2) not null,
  created_at timestamptz not null default now(),
  unique (closing_id, investor_id)
);

create index if not exists payouts_investor_id_idx on public.payouts(investor_id);

create table if not exists public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid references auth.users(id) on delete set null,
  action text not null,
  entity text not null,
  entity_id uuid,
  meta jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create or replace function public.can_view_property(p_property_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.is_admin()
    or public.is_product_owner()
    or exists (select 1 from public.properties p where p.id = p_property_id and p.created_by = auth.uid())
    or exists (select 1 from public.property_acquisitions a where a.property_id = p_property_id and a.seller_id = auth.uid())
    or exists (select 1 from public.property_sales s where s.property_id = p_property_id and s.buyer_id = auth.uid())
    or exists (select 1 from public.investments i where i.property_id = p_property_id and i.investor_id = auth.uid())
    or exists (select 1 from public.renovation_tasks t where t.property_id = p_property_id and t.assigned_to = auth.uid())
    or exists (select 1 from public.labour_entries le where le.property_id = p_property_id and le.labour_id = auth.uid());
$$;

create or replace view public.property_financials as
select
  p.id as property_id,
  p.title,
  p.status,
  coalesce(a.purchase_price, 0) as purchase_price,
  coalesce(sum(case when c.category = 'purchase_fee' then c.amount end), 0) as purchase_fees,
  coalesce(sum(case when c.category = 'renovation' then c.amount end), 0) as renovation_costs,
  coalesce(sum(case when c.category = 'holding' then c.amount end), 0) as holding_costs,
  coalesce(sum(case when c.category = 'selling_cost' then c.amount end), 0) as selling_costs,
  coalesce(s.sale_price, 0) as sale_price,
  coalesce(s.selling_fees, 0) as selling_fees,
  (
    coalesce(a.purchase_price, 0)
    + coalesce(sum(case when c.category = 'purchase_fee' then c.amount end), 0)
    + coalesce(sum(case when c.category = 'renovation' then c.amount end), 0)
    + coalesce(sum(case when c.category = 'holding' then c.amount end), 0)
    + coalesce(sum(case when c.category = 'selling_cost' then c.amount end), 0)
  ) as tc,
  (coalesce(s.sale_price, 0) - coalesce(s.selling_fees, 0)) as nsp,
  (
    (coalesce(s.sale_price, 0) - coalesce(s.selling_fees, 0))
    - (
      coalesce(a.purchase_price, 0)
      + coalesce(sum(case when c.category = 'purchase_fee' then c.amount end), 0)
      + coalesce(sum(case when c.category = 'renovation' then c.amount end), 0)
      + coalesce(sum(case when c.category = 'holding' then c.amount end), 0)
      + coalesce(sum(case when c.category = 'selling_cost' then c.amount end), 0)
    )
  ) as pl
from public.properties p
left join public.property_acquisitions a on a.property_id = p.id
left join public.property_sales s on s.property_id = p.id
left join public.property_costs c on c.property_id = p.id
where public.can_view_property(p.id)
group by p.id, p.title, p.status, a.purchase_price, s.sale_price, s.selling_fees;

alter view public.property_financials set (security_invoker = true);

create or replace view public.property_investment_summary as
select
  p.id as property_id,
  coalesce(sum(i.amount), 0) as total_invested,
  count(i.id) as investor_count
from public.properties p
left join public.investments i on i.property_id = p.id
where public.can_view_property(p.id)
group by p.id;

alter view public.property_investment_summary set (security_invoker = true);

alter table public.profiles enable row level security;
alter table public.user_roles enable row level security;
alter table public.properties enable row level security;
alter table public.property_acquisitions enable row level security;
alter table public.property_sales enable row level security;
alter table public.renovation_tasks enable row level security;
alter table public.labour_entries enable row level security;
alter table public.property_costs enable row level security;
alter table public.investments enable row level security;
alter table public.property_closings enable row level security;
alter table public.payouts enable row level security;
alter table public.audit_logs enable row level security;

create policy profiles_read_own
on public.profiles
for select
to authenticated
using (id = auth.uid() or public.is_admin());

create policy profiles_update_own
on public.profiles
for update
to authenticated
using (id = auth.uid() or public.is_admin())
with check (id = auth.uid() or public.is_admin());

create policy user_roles_read_own
on public.user_roles
for select
to authenticated
using (user_id = auth.uid() or public.is_admin());

create policy user_roles_admin_manage
on public.user_roles
for all
to authenticated
using (public.is_admin())
with check (public.is_admin());

create policy properties_read
on public.properties
for select
to authenticated
using (public.can_view_property(id));

create policy properties_admin_manage
on public.properties
for all
to authenticated
using (public.is_admin())
with check (public.is_admin());

create policy properties_insert_own
on public.properties
for insert
to authenticated
with check (created_by = auth.uid());

create policy properties_update_own
on public.properties
for update
to authenticated
using (created_by = auth.uid())
with check (created_by = auth.uid());

create policy acquisitions_read
on public.property_acquisitions
for select
to authenticated
using (public.can_view_property(property_id));

create policy acquisitions_admin_manage
on public.property_acquisitions
for all
to authenticated
using (public.is_admin())
with check (public.is_admin());

create policy acquisitions_insert_own
on public.property_acquisitions
for insert
to authenticated
with check (seller_id = auth.uid() and created_by = auth.uid());

create policy acquisitions_update_own
on public.property_acquisitions
for update
to authenticated
using (seller_id = auth.uid())
with check (seller_id = auth.uid());

create policy sales_read
on public.property_sales
for select
to authenticated
using (public.can_view_property(property_id));

create policy sales_admin_manage
on public.property_sales
for all
to authenticated
using (public.is_admin())
with check (public.is_admin());

create policy renovation_tasks_read
on public.renovation_tasks
for select
to authenticated
using (public.can_view_property(property_id));

create policy renovation_tasks_admin_manage
on public.renovation_tasks
for all
to authenticated
using (public.is_admin())
with check (public.is_admin());

create policy labour_entries_read
on public.labour_entries
for select
to authenticated
using (public.can_view_property(property_id));

create policy labour_entries_insert_own
on public.labour_entries
for insert
to authenticated
with check (labour_id = auth.uid() and created_by = auth.uid() and public.can_view_property(property_id));

create policy labour_entries_update_own
on public.labour_entries
for update
to authenticated
using (labour_id = auth.uid() or public.is_admin())
with check (labour_id = auth.uid() or public.is_admin());

create policy property_costs_read
on public.property_costs
for select
to authenticated
using (public.can_view_property(property_id));

create policy property_costs_admin_manage
on public.property_costs
for all
to authenticated
using (public.is_admin())
with check (public.is_admin());

create policy investments_read
on public.investments
for select
to authenticated
using (investor_id = auth.uid() or public.is_admin() or public.is_product_owner());

create policy investments_insert_own
on public.investments
for insert
to authenticated
with check (investor_id = auth.uid() and created_by = auth.uid());

create policy investments_admin_manage
on public.investments
for update
to authenticated
using (public.is_admin())
with check (public.is_admin());

create policy investments_admin_delete
on public.investments
for delete
to authenticated
using (public.is_admin());

create policy closings_read
on public.property_closings
for select
to authenticated
using (public.can_view_property(property_id));

create policy closings_admin_manage
on public.property_closings
for all
to authenticated
using (public.is_admin())
with check (public.is_admin());

create policy payouts_read
on public.payouts
for select
to authenticated
using (
  public.is_admin()
  or public.is_product_owner()
  or investor_id = auth.uid()
);

create policy payouts_admin_manage
on public.payouts
for all
to authenticated
using (public.is_admin())
with check (public.is_admin());

create policy audit_logs_admin_read
on public.audit_logs
for select
to authenticated
using (public.is_admin() or public.is_product_owner());

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, full_name)
  values (new.id, coalesce(new.raw_user_meta_data->>'full_name', ''))
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();
