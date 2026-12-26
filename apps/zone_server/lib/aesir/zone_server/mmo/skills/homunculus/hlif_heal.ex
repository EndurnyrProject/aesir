defmodule Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifHeal do
  @moduledoc """
  Healing Touch (HLIF_HEAL). Consumes one Red Slim Potion and restores the
  owning player's HP by `Combat.SkillHeal`'s recipe from Lif's level, INT and
  Brain Surgery rank (and its MATK in renewal) and the owner's received-heal
  bonuses. Kaite consumes a charge and sends that amount back to Lif.

  Both modes: the use checks its owner as `Shared.HomunculusMaster` does; a dead
  owner does not refuse it, the cast spends its SP and potion and shows and
  heals nothing. Once the potion is paid the effect shows the amount on the
  recipient, then that unit heals. The owner's magic immunity zeroes the
  amount before a bounce. Berserk and Saturday Night Fever zero the amount
  only when the heal does not bounce.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 8_001,
    name: :hlif_heal,
    hit: :normal,
    display_name: "Healing Touch",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :magic,
    sp_cost: [13, 16, 19, 22, 25],
    after_cast_delay: [renewal: [], pre_renewal: List.duplicate(2_000, 5)],
    after_cast_walk_delay: List.duplicate(1_000, 5),
    cooldown: [renewal: List.duplicate(20_000, 5), pre_renewal: List.duplicate(2_000, 5)],
    item_cost: [%{id: 545, amount: 1}]

  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Combat.SkillHeal
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Shared.HomunculusMaster
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Kaite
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

    cond do
      HomunculusMaster.owner_dead?(caster) ->
        {:local_effects, caster, [cost]}

      StatusStorage.has_status?(:player, caster.owner_character_id, :sc_kaite) ->
        {:local_effects, caster, [cost, {:homunculus, {:healing_touch, level, definition}}]}

      true ->
        {:local_effects, caster,
         [cost | owner_effects(caster, owner, amount(caster, owner, level), definition)]}
    end
  end

  @doc "Resolves a Healing Touch that may bounce after the owner's potion is paid."
  @spec settle_heal(HomunculusState.t(), pos_integer(), struct()) :: [Active.effect()]
  def settle_heal(%HomunculusState{} = caster, level, definition) do
    owner = {:player, caster.owner_character_id}
    restored = amount(caster, owner, level)

    if Kaite.claim_charge(owner) do
      ref = {:homunculus, caster.world_gid}
      [show(ref, restored, definition), DamageApplication.local_heal_effect(ref, restored, ref)]
    else
      owner_effects(caster, owner, restored, definition)
    end
  end

  defp owner_effects(caster, {:player, id} = owner, restored, definition) do
    if restored == 0 or StatusStorage.has_status?(:player, id, :sc_berserk) or
         StatusStorage.has_status?(:player, id, :sc_saturdaynightfever) do
      [show(owner, 0, definition)]
    else
      [
        show(owner, restored, definition),
        {:player, {:apply_heal, restored, {:homunculus, caster.world_gid}}}
      ]
    end
  end

  defp show(target, restored, definition),
    do: {:homunculus, {:show_effect, {:unit, target}, restored, definition}}

  defp amount(caster, {:player, id} = owner, level) do
    restored = SkillHeal.amount(SkillHeal.caster(caster), owner, definition().id, level, true)

    if StatusStorage.has_status?(:player, id, :sc_hermode) or
         (not StatusStorage.has_status?(:player, id, :sc_deadly_defeasance) and
            MagicDefense.immune?(owner)),
       do: 0,
       else: restored
  end
end
