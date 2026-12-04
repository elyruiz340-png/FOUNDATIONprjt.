-- Prevent branch-scoped managers from reading prices or price history for ingredients not assigned to their branch.
drop policy if exists food_cost_branch_prices_select on public.food_cost_branch_prices;
create policy food_cost_branch_prices_select on public.food_cost_branch_prices
for select to authenticated
using (
  public.edmel_is_restaurant_owner_admin(restaurant_id)
  or (
    public.edmel_has_branch_setting_permission(restaurant_id, branch_id, 'food_costing', 'view')
    and exists (
      select 1 from public.food_cost_ingredients i
      where i.id = food_cost_branch_prices.ingredient_id
        and i.restaurant_id = food_cost_branch_prices.restaurant_id
        and i.is_active = true
        and (
          (i.catalog_scope = 'independent' and i.owner_branch_id = food_cost_branch_prices.branch_id)
          or (i.catalog_scope = 'shared' and i.sharing_mode = 'all_branches')
          or (i.catalog_scope = 'shared' and i.sharing_mode = 'selected_branches'
            and exists (
              select 1 from public.food_cost_ingredient_branch_access a
              where a.restaurant_id = i.restaurant_id
                and a.ingredient_id = i.id
                and a.branch_id = food_cost_branch_prices.branch_id
            ))
        )
    )
  )
);
drop policy if exists food_cost_price_history_select on public.food_cost_price_history;
create policy food_cost_price_history_select on public.food_cost_price_history
for select to authenticated
using (
  public.edmel_is_restaurant_owner_admin(restaurant_id)
  or (
    public.edmel_has_branch_setting_permission(restaurant_id, branch_id, 'food_costing', 'view')
    and exists (
      select 1 from public.food_cost_ingredients i
      where i.id = food_cost_price_history.ingredient_id
        and i.restaurant_id = food_cost_price_history.restaurant_id
        and i.is_active = true
        and (
          (i.catalog_scope = 'independent' and i.owner_branch_id = food_cost_price_history.branch_id)
          or (i.catalog_scope = 'shared' and i.sharing_mode = 'all_branches')
          or (i.catalog_scope = 'shared' and i.sharing_mode = 'selected_branches'
            and exists (
              select 1 from public.food_cost_ingredient_branch_access a
              where a.restaurant_id = i.restaurant_id
                and a.ingredient_id = i.id
                and a.branch_id = food_cost_price_history.branch_id
            ))
        )
    )
  )
);