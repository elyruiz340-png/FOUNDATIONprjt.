-- Explicitly remove inherited broad table privileges from authenticated and anon.
-- RLS remains the row-level authorization layer; SQL grants are the table-level boundary.
revoke all on public.food_cost_ingredient_categories,
  public.food_cost_ingredients,
  public.food_cost_ingredient_branch_access,
  public.food_cost_branch_prices,
  public.food_cost_price_history
from anon, authenticated;

grant select, insert, update, delete on public.food_cost_ingredient_categories,
  public.food_cost_ingredients,
  public.food_cost_ingredient_branch_access,
  public.food_cost_branch_prices
to authenticated;

grant select on public.food_cost_price_history to authenticated;
revoke all on sequence public.food_cost_price_history_id_seq from anon, authenticated;