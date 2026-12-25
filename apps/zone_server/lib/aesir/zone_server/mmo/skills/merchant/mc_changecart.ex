defmodule Aesir.ZoneServer.Mmo.Skills.Merchant.McChangecart do
  @moduledoc """
  Change Cart (MC_CHANGECART, id 154). Self skill that lets the caster choose
  the cart's sprite tier.

  Requires a cart mounted when the cast begins (else `{:error, :cart}`). The
  cast spends its SP, shows its effect and offers the tiers the caster's base
  level permits (`CartHandler.permitted_cart_tiers/1`) as a choice that does
  not block the caster's other actions. Cancelling keeps the spent SP.

  A choice applies only while Change Cart is still learned; `CartHandler`
  rechecks Pushcart and base level. A valid choice can lower the tier or
  remount a cart removed while the menu was open.

  Renewal and pre-renewal agree on all of the above.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 154,
    name: :mc_changecart,
    display_name: "Change Cart",
    max_level: 1,
    target_type: :self,
    damage_type: :no_damage,
    sp_cost: [40],
    quest_skill: true,
    quest_owner_job: :merchant,
    damage_kind: :none

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Menu
  alias Aesir.ZoneServer.Unit.Player.Handlers.CartHandler
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats

  @behaviour Active
  @behaviour Menu

  @doc "The cast begins only with a cart mounted; without one the reply names the cart."
  @impl Active
  def begin_attempt(%{cart_type: 0}, _target, _level, _definition), do: {:error, :cart}
  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  def cast(caster, :self, level, definition) do
    Effect.show(caster, :self, level, definition)
    tiers = CartHandler.permitted_cart_tiers(base_level(caster))

    offer = %{
      skill_id: definition.id,
      kind: :OPTIONS,
      level: level,
      entry_ids: tiers,
      labels: Enum.map(tiers, &"Cart #{&1}"),
      context: %{nonblocking: true}
    }

    {:ok, %{caster | pending_menu_offer: offer}}
  end

  @impl Menu
  def on_menu_reply(caster, %{id: tier}, _level) do
    learned? = PlayerStats.skill_level(caster.stats, definition().id) > 0

    case learned? and CartHandler.change_cart_tier(caster, tier) do
      {:ok, updated} -> {:ok, updated}
      {:error, :no_cart} -> {:mount_cart, tier}
      _refused -> {:silent, caster}
    end
  end

  @spec base_level(map()) :: non_neg_integer()
  defp base_level(%{stats: %{progression: %{base_level: level}}}), do: level
end
