defmodule Aesir.ZoneServer.Mmo.Skills.Assassin.AsVenomknife do
  @moduledoc """
  Throw Venom Knife (AS_VENOMKNIFE). The Assassin platinum skill: throws one
  equipped dagger-class ammunition at 9 cells as a forced ranged hit that
  always poisons. Guard never blocks it.

  The cast end requires one ammunition unit whose subtype is a dagger.

  Renewal: 500% weapon damage, 35 SP, poison 18 s; ammunition ATK joins the
  equipment component. Pre-renewal: 100% weapon damage, 15 SP, poison 60 s;
  dagger-equipped hits do not add ammunition ATK.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 1004,
    name: :as_venomknife,
    shows_own_effect: true,
    ignore_edp: true,
    hit: :multi_hit,
    ignore_atk_card: true,
    ignore_auto_guard: true,
    ignore_cicada: true,
    display_name: "Throw Venom Knife",
    max_level: 1,
    target_type: :target_enemy,
    damage_type: :damage,
    range: 9,
    sp_cost: [renewal: [35], pre_renewal: [15]],
    duration: [renewal: [18_000], pre_renewal: [60_000]],
    duration2: [renewal: [18_000], pre_renewal: [60_000]],
    require_ammo: [:dagger],
    ammo_qty: [1],
    quest_skill: true,
    quest_owner_job: :assassin

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Inventory.Ammo
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @impl Active
  def cast(%PlayerState{} = caster, {:unit, target}, level, definition) do
    with {:ok, _row, _ammo} <- Ammo.equipped_ammo(caster.inventory) do
      opts = [
        skill_id: definition.id,
        skill_level: level,
        skill_ratio: skill_ratio(),
        skip_crit: true,
        skip_range: true,
        notify_on_survive: {self(), __MODULE__, {target_ref(target), level}}
      ]

      with :ok <- SkillAttack.execute_forced_no_card_attack(caster, target, opts),
           do: {:ok, caster}
    end
  end

  @doc "Poisons a target a connected throw left alive, once its notice reaches the caster's session."
  @impl Active
  def deferred({target, level}, caster) do
    apply_poison(caster, target, level, definition())
  end

  @doc "Renewal throws at 500% weapon damage; pre-renewal at 100%."
  @spec skill_ratio() :: pos_integer()
  def skill_ratio, do: if(GameMode.mode() == :renewal, do: 500, else: 100)

  defp apply_poison(caster, target, level, definition) do
    {target_type, target_id} = target_ref(target)

    _ =
      StatusInterpreter.apply_status(target_type, target_id, :sc_poison,
        val1: level,
        duration: hd(definition.duration),
        success_rate: 100,
        caster_id: caster.character_id,
        source_type: :player
      )

    :ok
  end

  defp target_ref({unit_type, unit_id}), do: {unit_type, unit_id}

  defp target_ref(target_id) do
    if UnitRegistry.unit_exists?(:mob, target_id),
      do: {:mob, target_id},
      else: {:player, target_id}
  end
end
