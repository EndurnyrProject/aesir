defmodule Aesir.ZoneServer.Mmo.Skills.Merchant.McCartrevolution do
  @moduledoc """
  Cart Revolution (MC_CARTREVOLUTION, id 153). Physical splash attack with
  knockback whose damage scales with the current cart weight; the cast begins
  only with a mounted cart, else `{:error, :cart}`.

  Max level 1, 1-cell splash, 2 cells of knockback, 12 SP. The hit takes the
  weapon element and then a forced neutral attribute step after defense. Like Arrow
  Shower the splash is centred on the target's cell and its native displacement
  goes through `Combat.execute_splash_attack` for one combined knockback.

  ## Damage formula

  `150 + 100 * cart_weight / cart_weight_max` percent of weapon damage: an empty
  cart hits for 150%, a full cart for 250%. `Cart.Weight.current_weight/1` and
  `Cart.Weight.max_weight/0` (`80_000`) use the one weight unit Aesir uses
  everywhere (item-db weight, e.g. Red Potion = 70).

  Renewal and pre-renewal agree: 150% weapon damage plus 1% per 1% of cart load (250% at a full cart, and the flat 250% for a caster without a cart), the weapon element followed by a forced neutral attribute step, a 1-cell splash around the target, 2 cells of knockback, 12 SP, one cell of reach, and a mounted cart to cast.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 153,
    name: :mc_cartrevolution,
    ignore_hilt_binding: true,
    forced_neutral: true,
    display_name: "Cart Revolution",
    max_level: 1,
    target_type: :target_enemy,
    shows_own_effect: true,
    target_trap: true,
    damage_type: :damage,
    range: 1,
    knockback: 2,
    splash_radius: 1,
    sp_cost: [12],
    quest_skill: true,
    quest_owner_job: :merchant,
    damage_splash: true

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Unit.Cart.Weight

  @behaviour Active

  @base_ratio 150

  # Every target is pushed west, whichever side of the centre it stands on.
  @west 2

  @doc "The cast begins only with a cart mounted; without one the reply names the cart."
  @impl Active
  def begin_attempt(%{cart_type: 0}, _target, _level, _definition), do: {:error, :cart}
  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  def cast(caster, {:unit, target_id}, level, definition) do
    with {:ok, %{position: {x, y}} = primary} <- Combat.resolve_combatant(target_id) do
      opts = [
        skill_id: definition.id,
        skill_level: level,
        skill_ratio: caster_ratio(caster),
        skip_crit: true,
        base_distance: definition.knockback,
        knockback_direction: @west,
        target_skill_units: true,
        shoot_range_los: true,
        hits_ice_wall: true,
        delivery: {:splash, {primary.unit_type, primary.unit_id}}
      ]

      _ = Combat.execute_splash_attack(caster, {x, y}, definition.splash_radius, opts)
      {:ok, caster}
    end
  end

  @max_ratio 250

  defp caster_ratio(%{cart: cart}), do: skill_ratio(cart)
  defp caster_ratio(_caster_without_cart), do: @max_ratio

  @doc """
  The skill ratio for the current cart load: `150 + 100 * current/max` (clamped at
  250% by the cart cap). Heavier carts hit harder. A caster with no cart at all
  (a mob) hits at the 250% ceiling.
  """
  @spec skill_ratio(Weight.cart()) :: pos_integer()
  def skill_ratio(cart) do
    @base_ratio + div(100 * Weight.current_weight(cart), Weight.max_weight())
  end
end
