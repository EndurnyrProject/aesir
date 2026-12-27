defmodule Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsHammerfall do
  @moduledoc """
  Hammer Fall (BS_HAMMERFALL). One second after the cast, tries to stun every enemy
  around the targeted cell. The radius is 2 cells through level 5 and 12 above it.
  Players pay 10 SP and need a bladed or blunt weapon.

  Renewal stuns for 4.5 s; pre-renewal for 5 s.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 110,
    name: :bs_hammerfall,
    requires: [],
    display_name: "Hammer Fall",
    max_level: 5,
    target_type: :ground,
    damage_type: :no_damage,
    range: 1,
    splash_radius: [2, 2, 2, 2, 2, 12],
    sp_cost: List.duplicate(10, 5),
    duration: [renewal: List.duplicate(4_500, 5), pre_renewal: List.duplicate(5_000, 5)],
    duration2: [renewal: List.duplicate(4500, 5), pre_renewal: List.duplicate(5000, 5)],
    require_weapon: [:dagger, :one_handed_sword, :one_handed_axe, :two_handed_axe, :mace],
    damage_splash: true

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastEnd
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.TimedStatus
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Ref

  @behaviour Active

  @delay_ms 1_000

  @typedoc """
  The ground impact captured when Hammer Fall is cast: the caster, the cell and
  level, and the enemies standing in the area then (the reference arms one
  stun timer per target it found at cast end, keeping that target's id).
  """
  @type impact :: %{
          optional(:deferred_epoch) => non_neg_integer(),
          caster_id: pos_integer(),
          map_name: String.t(),
          center: {integer(), integer()},
          level: pos_integer(),
          targets: [Ref.t()]
        }

  @impl Active
  def cast(caster, {:ground, x, y}, level, definition) do
    caster_id = Active.caster_unit_id(caster)
    map_name = caster.map_name
    radius = Definition.splash_radius_at_level(definition, level)
    source = if is_struct(caster, MobState), do: MobState.to_combatant(caster), else: caster_id

    # The reference's ground cast end re-enters its no-damage cast end for every
    # enemy in the area at once: each target's cast-end tail runs then, and its
    # own one-second stun timer is armed from there with that target's id.
    targets = Combat.splash_targets(map_name, {x, y}, radius, source)
    Enum.each(targets, &perform_castend_tail(caster, &1))

    payload = %{
      caster_id: caster_id,
      deferred_epoch: caster.deferred_epoch,
      map_name: map_name,
      center: {x, y},
      level: level,
      targets: targets
    }

    Skill.defer(__MODULE__, payload, @delay_ms)
    {:ok, caster}
  end

  @doc """
  Attempts Hammer Fall's delayed stun on the enemies the cast captured.

  The reference's timer keeps each target's id and stuns it only while that
  target and the caster are still alive and on the same map; a target that left
  the area keeps its stun and one that entered after the cast never gets one.
  """
  @impl Active
  @spec deferred(impact(), PlayerState.t() | MobState.t()) :: :ok
  def deferred(impact, caster) do
    if TimedStatus.current?(caster, impact) do
      source = Active.target_unit_ref(caster, :self)

      impact.targets
      |> Enum.filter(&TimedStatus.present?(&1, impact))
      |> Enum.each(&stun(&1, impact.level, source))
    end

    :ok
  end

  # The cast-end tail of one target, as the reference's per-target re-entry
  # makes it: the monster's skill-used event and, for the player caster, the
  # on-skill procs for that target too.
  defp perform_castend_tail(%PlayerState{} = caster, target_ref),
    do: CastEnd.complete_target(caster, definition().id, {:unit, target_ref}, on_skill: true)

  defp perform_castend_tail(_no_player_caster, _target_ref), do: :ok

  # Every enemy the area held is stunned, whatever its type: the reference's
  # re-entry checks players, monsters, homunculi, mercenaries and elementals.
  # Its timer applies the status to the recorded target, so an enemy player on
  # a PvP map is stunned too.
  defp stun({unit_type, target_id}, level, {source_type, caster_id}) do
    opts = [
      caster_id: caster_id,
      val1: level,
      duration: Definition.duration2_at_level(definition(), level),
      success_rate: min(20 + level * 10, 50 + level * 5)
    ]

    opts = if source_type == :mob, do: Keyword.put(opts, :source_type, :mob), else: opts
    StatusInterpreter.apply_status(unit_type, target_id, :sc_stun, opts)
  end
end
