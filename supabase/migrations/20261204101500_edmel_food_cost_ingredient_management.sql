-- EDMEL Phase 2: Ingredient Management foundation
-- Tenant-scoped catalog, branch visibility, branch prices, and immutable price history.

create table if not exists public.food_cost_ingredient_categories (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 80),
  description text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint food_cost_ingredient_categories_id_restaurant_unique unique (id, restaurant_id)
);

create unique index if not exists food_cost_ingredient_categories_name_uq
  on public.food_cost_ingredient_categories (restaurant_id, lower(name));

create table if not exists public.food_cost_ingredients (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants(id) on delete cascade,
  category_id uuid,
  name text not null check (length(btrim(name)) between 1 and 120),
  base_unit text not null check (base_unit in ('kg','g','L','ml','pcs')),
  catalog_scope text not null check (catalog_scope in ('shared','independent')),
  sharing_mode text,
  owner_branch_id uuid,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint food_cost_ingredients_id_restaurant_unique unique (id, restaurant_id),
  constraint food_cost_ingredients_category_fk
    foreign key (category_id, restaurant_id)
    references public.food_cost_ingredient_categories(id, restaurant_id) on delete restrict,
  constraint food_cost_ingredients_owner_branch_fk
    foreign key (owner_branch_id, restaurant_id)
    references public.restaurant_branches(id, restaurant_id) on delete restrict,
  constraint food_cost_ingredients_scope_check check (
    (catalog_scope = 'shared' and owner_branch_id is null and sharing_mode in ('all_branches','selected_branches'))
    or
    (catalog_scope = 'independent' and owner_branch_id is not null and sharing_mode is null)
  )
);

create unique index if not exists food_cost_ingredients_name_scope_uq
  on public.food_cost_ingredients (
    restaurant_id, lower(name), catalog_scope,
    coalesce(owner_branch_id, '00000000-0000-0000-0000-000000000000'::uuid)
  );

create index if not exists food_cost_ingredients_restaurant_active_idx
  on public.food_cost_ingredients (restaurant_id, is_active, name);

create table if not exists public.food_cost_ingredient_branch_access (
  restaurant_id uuid not null,
  ingredient_id uuid not null,
  branch_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (restaurant_id, ingredient_id, branch_id),
  constraint food_cost_ingredient_branch_access_ingredient_fk
    foreign key (ingredient_id, restaurant_id)
    references public.food_cost_ingredients(id, restaurant_id) on delete cascade,
  constraint food_cost_ingredient_branch_access_branch_fk
    foreign key (branch_id, restaurant_id)
    references public.restaurant_branches(id, restaurant_id) on delete cascade
);

create index if not exists food_cost_ingredient_branch_access_branch_idx
  on public.food_cost_ingredient_branch_access (restaurant_id, branch_id);

create table if not exists public.food_cost_branch_prices (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null,
  ingredient_id uuid not null,
  branch_id uuid not null,
  price_amount numeric(14,4) not null check (price_amount > 0),
  price_unit text not null check (price_unit in ('kg','g','L','ml','pcs')),
  effective_from date not null default current_date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint food_cost_branch_prices_one_per_branch unique (restaurant_id, ingredient_id, branch_id),
  constraint food_cost_branch_prices_ingredient_fk
    foreign key (ingredient_id, restaurant_id)
    references public.food_cost_ingredients(id, restaurant_id) on delete restrict,
  constraint food_cost_branch_prices_branch_fk
    foreign key (branch_id, restaurant_id)
    references public.restaurant_branches(id, restaurant_id) on delete restrict
);

create index if not exists food_cost_branch_prices_branch_idx
  on public.food_cost_branch_prices (restaurant_id, branch_id, ingredient_id);

create table if not exists public.food_cost_price_history (
  id bigint generated always as identity primary key,
  restaurant_id uuid not null,
  ingredient_id uuid not null,
  branch_id uuid not null,
  price_amount numeric(14,4) not null check (price_amount > 0),
  price_unit text not null check (price_unit in ('kg','g','L','ml','pcs')),
  effective_from date not null,
  recorded_at timestamptz not null default now(),
  recorded_by uuid default auth.uid(),
  constraint food_cost_price_history_ingredient_fk
    foreign key (ingredient_id, restaurant_id)
    references public.food_cost_ingredients(id, restaurant_id) on delete restrict,
  constraint food_cost_price_history_branch_fk
    foreign key (branch_id, restaurant_id)
    references public.restaurant_branches(id, restaurant_id) on delete restrict
);

create index if not exists food_cost_price_history_lookup_idx
  on public.food_cost_price_history (restaurant_id, branch_id, ingredient_id, recorded_at desc);

create or replace function public.edmel_food_cost_validate_branch_price()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_base_unit text;
  v_scope text;
  v_owner_branch uuid;
  v_sharing_mode text;
begin
  select i.base_unit, i.catalog_scope, i.owner_branch_id, i.sharing_mode
    into v_base_unit, v_scope, v_owner_branch, v_sharing_mode
  from public.food_cost_ingredients i
  where i.id = new.ingredient_id and i.restaurant_id = new.restaurant_id;

  if not found then
    raise exception 'Ingredient does not belong to this restaurant';
  end if;
  if new.price_unit <> v_base_unit then
    raise exception 'Purchase price unit must match the ingredient base unit (%)', v_base_unit;
  end if;
  if v_scope = 'independent' and v_owner_branch <> new.branch_id then
    raise exception 'Independent ingredients can only be priced in their owning branch';
  end if;
  if v_scope = 'shared' and v_sharing_mode = 'selected_branches'
     and not exists (
       select 1 from public.food_cost_ingredient_branch_access a
       where a.restaurant_id = new.restaurant_id
         and a.ingredient_id = new.ingredient_id
         and a.branch_id = new.branch_id
     ) then
    raise exception 'This shared ingredient is not assigned to the selected branch';
  end if;
  if v_scope = 'shared' and v_sharing_mode = 'all_branches'
     and not exists (
       select 1 from public.restaurant_branches b
       where b.id = new.branch_id and b.restaurant_id = new.restaurant_id
     ) then
    raise exception 'Branch does not belong to this restaurant';
  end if;
  return new;
end;
$function$;

drop trigger if exists food_cost_branch_prices_validate on public.food_cost_branch_prices;
create trigger food_cost_branch_prices_validate
before insert or update on public.food_cost_branch_prices
for each row execute function public.edmel_food_cost_validate_branch_price();

create or replace function public.edmel_food_cost_record_price_history()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'INSERT'
     or new.price_amount is distinct from old.price_amount
     or new.price_unit is distinct from old.price_unit
     or new.effective_from is distinct from old.effective_from then
    insert into public.food_cost_price_history
      (restaurant_id, ingredient_id, branch_id, price_amount, price_unit, effective_from, recorded_by)
    values
      (new.restaurant_id, new.ingredient_id, new.branch_id, new.price_amount, new.price_unit, new.effective_from, auth.uid());
  end if;
  return new;
end;
$function$;

drop trigger if exists food_cost_branch_prices_history on public.food_cost_branch_prices;
create trigger food_cost_branch_prices_history
after insert or update on public.food_cost_branch_prices
for each row execute function public.edmel_food_cost_record_price_history();

create or replace function public.edmel_food_cost_prevent_history_mutation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  raise exception 'Food cost price history is immutable';
end;
$function$;

drop trigger if exists food_cost_price_history_immutable on public.food_cost_price_history;
create trigger food_cost_price_history_immutable
before update or delete on public.food_cost_price_history
for each row execute function public.edmel_food_cost_prevent_history_mutation();

alter table public.food_cost_ingredient_categories enable row level security;
alter table public.food_cost_ingredients enable row level security;
alter table public.food_cost_ingredient_branch_access enable row level security;
alter table public.food_cost_branch_prices enable row level security;
alter table public.food_cost_price_history enable row level security;

drop policy if exists food_cost_categories_select on public.food_cost_ingredient_categories;
create policy food_cost_categories_select on public.food_cost_ingredient_categories
for select to authenticated
using (
  public.edmel_is_restaurant_owner_admin(restaurant_id)
  or exists (
    select 1 from public.restaurant_branches b
    where b.restaurant_id = food_cost_ingredient_categories.restaurant_id
      and b.is_active = true
      and public.edmel_has_branch_setting_permission(b.restaurant_id, b.id, 'food_costing', 'view')
  )
);

drop policy if exists food_cost_categories_manage on public.food_cost_ingredient_categories;
create policy food_cost_categories_manage on public.food_cost_ingredient_categories
for all to authenticated
using (public.edmel_is_restaurant_owner_admin(restaurant_id))
with check (public.edmel_is_restaurant_owner_admin(restaurant_id));

drop policy if exists food_cost_ingredients_select on public.food_cost_ingredients;
create policy food_cost_ingredients_select on public.food_cost_ingredients
for select to authenticated
using (
  public.edmel_is_restaurant_owner_admin(restaurant_id)
  or exists (
    select 1 from public.restaurant_branches b
    where b.restaurant_id = food_cost_ingredients.restaurant_id
      and b.is_active = true
      and public.edmel_has_branch_setting_permission(b.restaurant_id, b.id, 'food_costing', 'view')
      and (
        (food_cost_ingredients.catalog_scope = 'independent' and food_cost_ingredients.owner_branch_id = b.id)
        or
        (food_cost_ingredients.catalog_scope = 'shared' and food_cost_ingredients.sharing_mode = 'all_branches')
        or
        (food_cost_ingredients.catalog_scope = 'shared'
          and food_cost_ingredients.sharing_mode = 'selected_branches'
          and exists (
            select 1 from public.food_cost_ingredient_branch_access a
            where a.restaurant_id = food_cost_ingredients.restaurant_id
              and a.ingredient_id = food_cost_ingredients.id
              and a.branch_id = b.id
          ))
      )
  )
);

drop policy if exists food_cost_ingredients_manage on public.food_cost_ingredients;
create policy food_cost_ingredients_manage on public.food_cost_ingredients
for all to authenticated
using (public.edmel_is_restaurant_owner_admin(restaurant_id))
with check (
  public.edmel_is_restaurant_owner_admin(restaurant_id)
  and (
    (catalog_scope = 'shared' and owner_branch_id is null)
    or
    (catalog_scope = 'independent' and owner_branch_id is not null
      and exists (
        select 1 from public.restaurant_branches b
        where b.id = owner_branch_id and b.restaurant_id = restaurant_id
      ))
  )
);

drop policy if exists food_cost_branch_access_select on public.food_cost_ingredient_branch_access;
create policy food_cost_branch_access_select on public.food_cost_ingredient_branch_access
for select to authenticated
using (
  public.edmel_is_restaurant_owner_admin(restaurant_id)
  or public.edmel_has_branch_setting_permission(restaurant_id, branch_id, 'food_costing', 'view')
);

drop policy if exists food_cost_branch_access_manage on public.food_cost_ingredient_branch_access;
create policy food_cost_branch_access_manage on public.food_cost_ingredient_branch_access
for all to authenticated
using (public.edmel_is_restaurant_owner_admin(restaurant_id))
with check (public.edmel_is_restaurant_owner_admin(restaurant_id));

drop policy if exists food_cost_branch_prices_select on public.food_cost_branch_prices;
create policy food_cost_branch_prices_select on public.food_cost_branch_prices
for select to authenticated
using (
  public.edmel_is_restaurant_owner_admin(restaurant_id)
  or public.edmel_has_branch_setting_permission(restaurant_id, branch_id, 'food_costing', 'view')
);

drop policy if exists food_cost_branch_prices_manage on public.food_cost_branch_prices;
create policy food_cost_branch_prices_manage on public.food_cost_branch_prices
for all to authenticated
using (public.edmel_is_restaurant_owner_admin(restaurant_id))
with check (public.edmel_is_restaurant_owner_admin(restaurant_id));

drop policy if exists food_cost_price_history_select on public.food_cost_price_history;
create policy food_cost_price_history_select on public.food_cost_price_history
for select to authenticated
using (
  public.edmel_is_restaurant_owner_admin(restaurant_id)
  or public.edmel_has_branch_setting_permission(restaurant_id, branch_id, 'food_costing', 'view')
);

revoke all on public.food_cost_ingredient_categories,
  public.food_cost_ingredients,
  public.food_cost_ingredient_branch_access,
  public.food_cost_branch_prices,
  public.food_cost_price_history from anon;

grant select, insert, update, delete on public.food_cost_ingredient_categories,
  public.food_cost_ingredients,
  public.food_cost_ingredient_branch_access,
  public.food_cost_branch_prices to authenticated;
grant select on public.food_cost_price_history to authenticated;
grant usage, select on sequence public.food_cost_price_history_id_seq to authenticated;

revoke all on function public.edmel_food_cost_validate_branch_price() from public, anon, authenticated;
revoke all on function public.edmel_food_cost_record_price_history() from public, anon, authenticated;
revoke all on function public.edmel_food_cost_prevent_history_mutation() from public, anon, authenticated;
