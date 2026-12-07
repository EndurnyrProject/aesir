defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkJumpkick do
  @moduledoc """
  Flying Kick (TK_JUMPKICK) leaps onto an enemy's cell and kicks it once, in
  both modes.

  At cast end the caster must still have the target as an enemy (else the cast
  fails, its SP spent). A player that was running stops running there without
  earning Spurt, and the kick becomes a running kick. The caster then moves
  onto the target's cell when the straight line to it is open, stopping its
  walk and attack, and kicks from the cell it landed on. A blocked line keeps
  the caster in place with no kick; a landing warp drops the kick. The SP is
  spent either way.

  The kick is a weapon hit split into three equal divisions. Its ratio is 30 +
  10 × level percent, or 4 × base level percent while a Tumbling block's
  window is open, or else for a running kick 4 × base level percent, doubled
  under Spurt. A connected kick on a surviving player who is no Soul Linker
  and holds no Preserve ends its Soul Links (the Golem, Shadow, Falcon and
  Fairy souls included), Full Adrenaline Rush, Kaite, Kaahi, One-Hand Quicken
  and Berserk Potion. The kick ends any open kick window.

  It costs 70 SP at level 1, 10 less per level, with no cast time or delay.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 421,
    name: :tk_jumpkick,
    hit: :multi_hit,
    display_name: "Flying Kick",
    requires: [],
    max_level: 7,
    target_type: :target_enemy,
    damage_type: :no_damage,
    shows_own_effect: true,
    keeps_walk: true,
    range: 9,
    element: :weapon,
    hit_count: -3,
    sp_cost: [70, 60, 50, 40, 30, 20, 10]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.Relationship
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler, as: MobMovement
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @soul_linker JobMapid.from_job(:soul_linker)
  @stripped [
    :sc_spirit,
    :sc_adrenaline2,
    :sc_kaite,
    :sc_kaahi,
    :sc_onehand,
    :sc_aspdpotion2,
    :sc_soulgolem,
    :sc_soulshadow,
    :sc_soulfalcon,
    :sc_soulfairy
  ]

  @doc "Soul Linkers cannot start the cast."
  @impl Active
  def begin_attempt(caster, _target, _level, _definition), do: TaekwonCombo.stance_attempt(caster)

  @impl Active
  def mob_cast(caster, {:unit, type, id}, level, definition, _row),
    do: cast(caster, {:unit, {type, id}}, level, definition)

  def mob_cast(_caster, _target, _level, _definition, _row), do: {:error, :invalid_target}

  @impl Active
  def cast(%PlayerState{} = caster, {:unit, _target} = aimed, level, definition) do
    {caster, running?} = stop_at_cast_end(caster, definition)
    kick(caster, aimed, level, running?, definition)
  end

  def cast(%MobState{} = caster, {:unit, _target} = aimed, level, definition),
    do: kick(caster, aimed, level, false, definition)

  def cast(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  # The source ends a running caster's Running before stopping its walk, so it
  # earns no Spurt, and marks the kick as a running kick. The definition keeps
  # the walk for this reason; the stop runs here instead.
  defp stop_at_cast_end(%PlayerState{running: nil} = caster, definition),
    do: {MovementHandler.stop_at_cast_end(caster, stopping(definition)), false}

  defp stop_at_cast_end(%PlayerState{character_id: id} = caster, definition) do
    :ok = TaekwonRunning.stop_running(:player, id)
    stopped = MovementHandler.stop_at_cast_end(caster, stopping(definition))

    if is_nil(stopped.running),
      do: {stopped, true},
      else: {TaekwonRunning.stop_for_kick(stopped), true}
  end

  defp stopping(%Definition{} = definition), do: %{definition | keeps_walk: false}

  defp kick(caster, aimed, level, running?, definition) do
    ref = Active.target_unit_ref(caster, aimed)

    with true <- enemy?(caster, aimed, ref, definition),
         {:ok, {x, y}} <- position_on_map(caster, ref) do
      case ForcedMovement.plan(caster, x, y, path: :line) do
        {:ok, plan} -> land(caster, plan, {:strike, ref, level, running?})
        {:error, reason} -> {:ok, refused(caster, reason)}
      end
    else
      _not_enemy -> {:failed, caster, :skill_failed}
    end
  end

  defp enemy?(%PlayerState{} = caster, aimed, _ref, definition),
    do: CastConditions.check_target(caster, aimed, definition) == :ok

  defp enemy?(%MobState{} = caster, _aimed, ref, _definition) do
    case TargetResolver.resolve_combatant(ref) do
      {:ok, target} -> Relationship.enemy?(MobState.to_combatant(caster), target)
      {:error, _reason} -> false
    end
  end

  defp position_on_map(%{map_name: map_name}, ref) do
    case TargetResolver.resolve_target_position(ref) do
      {:ok, _type, {x, y, ^map_name}} -> {:ok, {x, y}}
      _elsewhere -> :error
    end
  end

  defp land(%PlayerState{} = caster, plan, payload),
    do:
      {:ok,
       PlayerState.put_pending_forced_movement(caster, %{
         plan
         | then: [{:call, __MODULE__, payload}]
       })}

  defp land(%MobState{} = caster, %ForcedMovement{x: x, y: y}, payload),
    do: {:ok, strike(payload, MobMovement.relocate(caster, x, y))}

  defp refused(%PlayerState{} = caster, reason), do: ForcedMovement.refused(caster, reason)

  defp refused(%MobState{} = caster, :unreachable),
    do: caster |> MobState.stop_movement() |> MobState.stop_attack()

  defp refused(caster, :restricted), do: caster

  @doc """
  Kicks from the cell the caster landed on, when the target still stands on
  the caster's map, then ends any open kick window.
  """
  @impl Active
  def movement_step(payload, %PlayerState{} = caster, _context),
    do: {:ok, strike(payload, caster)}

  defp strike({:strike, ref, level, running?}, caster) do
    now = System.monotonic_time(:millisecond)

    with {:ok, _cell} <- position_on_map(caster, ref),
         {:ok, _report} <-
           Combat.execute_skill_attack(
             caster,
             ref,
             [
               skill_id: 421,
               skill_level: level,
               skill_ratio: ratio(caster, level, running?, now),
               hit_divisions: Definition.hit_count_at_level(definition(), level),
               skip_range: true,
               skip_crit: true,
               report_hit: true
             ] ++ notice(ref)
           ) do
      end_window(caster, now)
    else
      _no_kick -> caster
    end
  end

  defp end_window(%PlayerState{} = caster, now), do: TaekwonCombo.advance(caster, 421, now)
  defp end_window(caster, _now), do: caster

  defp ratio(caster, level, running?, now) do
    cond do
      tumbled?(caster, now) -> 4 * base_level(caster)
      running? -> 4 * base_level(caster) * if(spurt?(caster), do: 2, else: 1)
      true -> 30 + 10 * level
    end
  end

  defp tumbled?(%PlayerState{} = caster, now), do: TaekwonCombo.tumble_armed?(caster, now)
  defp tumbled?(_caster, _now), do: false

  defp spurt?(%PlayerState{character_id: id}),
    do: StatusStorage.has_status?(:player, id, :sc_spurt)

  defp base_level(%PlayerState{stats: %{progression: %{base_level: level}}}), do: level

  defp notice({:player, _id} = ref), do: [notify_on_survive: {self(), __MODULE__, ref}]
  defp notice(_ref), do: []

  @doc """
  The kick's additional effect on a player it connected with and left alive:
  unless the player is a Soul Linker or holds Preserve, it loses the statuses
  the kick ends.
  """
  @impl Active
  def deferred({:player, id} = ref, _caster) do
    with {:ok, _pid, %PlayerState{} = target, :player} <- TargetResolver.resolve(ref),
         true <- Unit.living?(target),
         false <- soul_linker?(target),
         false <- StatusStorage.has_status?(:player, id, :sc_preserve) do
      StatusInterpreter.remove_statuses(:player, id, @stripped)
    end

    :ok
  end

  defp soul_linker?(%PlayerState{stats: %{progression: %{job_id: job_id}}}),
    do: JobMapid.from_job(job_id) == @soul_linker

  defp soul_linker?(_target), do: false
end
