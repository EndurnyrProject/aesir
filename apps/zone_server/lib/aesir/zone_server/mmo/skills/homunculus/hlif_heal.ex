defmodule Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifHeal do
  @moduledoc """
  Healing Touch (HLIF_HEAL). Consumes one Red Slim Potion and restores the
  owning player's HP by `Combat.SkillHeal`'s recipe from Lif's level, INT and
  Brain Surgery rank (and its MATK in renewal) and the owner's received-heal
  bonuses. The Homunculus is never healed by this skill.

  Both modes: the use checks its owner as `Shared.HomunculusMaster` does; a dead
  owner does not refuse it, the cast spends its SP and potion and shows and
  heals nothing. Once the potion is paid the effect shows the amount on the
  owner, then the owner heals; an owner in Berserk, Saturday Night Fever or
  Hermode, or immune to magic, shows 0 and heals nothing.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    id: 8_001,
    name: :hlif_heal,
    hit: :normal,
    display_name: "Healing Touch",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :magic,
    sp_cost: [13, 16, 19, 22, 25],
    cooldown: List.duplicate(20_000, 5),
    item_cost: [%{id: 545, amount: 1}]

  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Combat.SkillHeal
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Shared.HomunculusMaster
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState

  @behaviour Active

  @impl Active
  def validate(%HomunculusState{} = caster, :self, level, definition) do
    with {:ok, _owner} <- HomunculusMaster.check(caster, level, definition), do: :ok
  end

  @impl Active
  def cast(
        %HomunculusState{} = caster,
        :self,
        level,
        %{item_cost: [%{id: item_id, amount: amount}]} = definition
      ) do
    cost = {:owner_item_cost, item_id, amount}
    owner = {:player, caster.owner_character_id}

    if HomunculusMaster.owner_dead?(caster) do
      {:local_effects, caster, [cost]}
    else
      restored = amount(caster, owner, level)
      shown = {:homunculus, {:show_effect, {:unit, owner}, restored, definition}}
      {:local_effects, caster, [cost, shown | heal(caster, restored)]}
    end
  end

  defp heal(_caster, 0), do: []

  defp heal(caster, restored),
    do: [{:player, {:apply_heal, restored, {:homunculus, caster.world_gid}}}]

  defp heal_voided?({type, id} = owner) do
    Enum.any?([:sc_hermode, :sc_berserk, :sc_saturdaynightfever], fn status ->
      StatusStorage.has_status?(type, id, status)
    end) or MagicDefense.immune?(owner)
  end

  defp amount(caster, owner, level) do
    if heal_voided?(owner),
      do: 0,
      else: SkillHeal.amount(SkillHeal.caster(caster), owner, definition().id, level, true)
  end
end
