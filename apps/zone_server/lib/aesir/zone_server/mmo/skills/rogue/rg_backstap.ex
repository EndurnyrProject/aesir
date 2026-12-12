defmodule Aesir.ZoneServer.Mmo.Skills.Rogue.RgBackstap do
  @moduledoc """
  Back Stab (RG_BACKSTAP), a rear melee attack that breaks the caster's Hiding.

  Both modes deal 300 plus 40 per level percent (a bow halves the part above
  the base 100) for 16 SP with a 0.5 s delay. Renewal: no rear requirement,
  the caster first slips to the cell behind the target (a cell it cannot reach,
  or a warp fired by the landing, fails the skill), then Hiding ends and the
  strike comes from the landed cell (a player runs both as the move's landing
  steps, `movement_step/3`; a monster lands within its cast), the hit is rolled
  with the level added to the raw hit rate, a
  dagger repeats the one calculated damage over two hits, a 5 plus 2 per level
  percent 4.5 s stun lands on hit, and a
  0.5 s cooldown applies. Pre-renewal: the caster must already stand behind the
  target, the hit never misses, and there is no stun or cooldown. In both
  modes a caster on the target's own cell, and in pre-renewal one not behind
  it, is refused silently before the cost is paid (`validate/4`). In both
  modes the caster's Hiding ends, then the target turns to face the way the
  caster came from (back toward the caster in pre-renewal, away from it after
  the renewal slip), then the strike lands.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 212,
    name: :rg_backstap,
    shows_own_effect: true,
    requires: [],
    display_name: "Back Stab",
    max_level: 10,
    target_type: :target_enemy,
    damage_type: :damage,
    ignore_flee: [renewal: false, pre_renewal: true],
    range: 1,
    hit_count: 1,
    sp_cost: List.duplicate(16, 10),
    after_cast_delay: List.duplicate(500, 10),
    cooldown: [renewal: List.duplicate(500, 10), pre_renewal: []],
    allow_when_hidden: [renewal: false, pre_renewal: true]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Facing
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats

  @behaviour Active

  @doc """
  Refuses silently, before anything is paid, a caster standing on the target's
  cell and, in pre-renewal, one not standing behind the target.
  """
  @impl Active
  def validate(caster, {:unit, target_ref}, _level, _definition) do
    case TargetResolver.resolve(target_ref) do
      {:ok, _pid, target, _target_type} -> check_position(caster, target)
      {:error, _reason} -> :ok
    end
  end

  def validate(_caster, _target, _level, _definition), do: :ok

  @doc """
  The position check alone: the caster may not stand on the target's cell nor,
  in pre-renewal, anywhere but behind the target. A skill unit faces north.
  """
  @spec check_position(map(), map()) :: :ok | {:error, :target_restricted}
  def check_position(%{x: x, y: y}, %{x: x, y: y}), do: {:error, :target_restricted}

  def check_position(caster, %Cell{x: x, y: y}),
    do: check_position(caster, %{x: x, y: y, dir: 0})

  def check_position(caster, target) do
    if GameMode.mode() == :pre_renewal and not Geometry.behind?(caster, target),
      do: {:error, :target_restricted},
      else: :ok
  end

  @impl Active
  def cast(caster, {:unit, target_ref}, level, definition) do
    with {:ok, _pid, target, target_type} <- TargetResolver.resolve(target_ref) do
      payload =
        {target_type, target_ref, level, turn_direction(caster, target),
         strike_opts(caster, definition, level)}

      case approach(caster, target) do
        {:ok, nil} ->
          strike_in_place(caster, payload)

        {:ok, destination} ->
          slip(caster, destination, payload)

        # The reference reports a failed reposition from inside the
        # implementation, after the requirement is paid.
        {:error, reason} ->
          {:failed, refused(caster, reason), reason}
      end
    end
  end

  @doc """
  Strikes from the cell a renewal player landed on, once its Hiding ended. A
  strike that finds no target leaves the caster as it is.
  """
  @impl Active
  def movement_step(payload, caster, _context) do
    _ = strike(caster, payload)
    {:ok, caster}
  end

  # An unreachable slip cell still stops the caster's walk and attack.
  defp refused(caster, :invalid_destination),
    do: ForcedMovement.refused(caster, :unreachable)

  defp refused(caster, _reason), do: caster

  defp strike_in_place(caster, payload) do
    break_hiding(caster)
    with :ok <- strike(caster, payload), do: {:ok, caster}
  end

  defp strike_opts(caster, definition, level) do
    mode_opts(level) ++
      [
        skill_id: definition.id,
        skill_level: level,
        skill_ratio: backstab_ratio(caster, level),
        hit_divisions: hit_divisions(caster, definition, level),
        skip_range: true
      ]
  end

  defp strike(attacker, {target_type, target_ref, level, dir, opts}) do
    :ok = Facing.request_turn({target_type, unit_id(target_ref)}, dir)

    Combat.execute_skill_attack(
      attacker,
      target_ref,
      opts ++ rider(target_type, target_ref, level)
    )
  end

  # The target turns to face back along the line the caster struck from,
  # measured from the caster's cell when the cast completes.
  defp turn_direction(%{x: x, y: y}, %{x: target_x, y: target_y}),
    do: rem(Geometry.facing({x, y}, {target_x, target_y}) + 4, 8)

  # Renewal's stun is the strike's additional effect.
  defp rider(target_type, target_ref, level) do
    if GameMode.mode() == :renewal,
      do: [notify_on_survive: {self(), __MODULE__, {target_type, unit_id(target_ref), level}}],
      else: []
  end

  @doc """
  Rolls renewal's stun on a target a connected strike left alive, once its
  notice reaches the caster's session.
  """
  @impl Active
  def deferred({target_type, target_id, level}, caster),
    do: apply_stun(caster, target_type, target_id, level)

  defp approach(caster, target) do
    case GameMode.mode() do
      :renewal ->
        slip_destination(caster, target)

      :pre_renewal ->
        if Geometry.behind?(caster, target), do: {:ok, nil}, else: {:error, :must_be_behind}
    end
  end

  defp mode_opts(level) do
    case GameMode.mode() do
      :renewal -> [raw_hit_rate_bonus: level]
      :pre_renewal -> [ignore_flee: true]
    end
  end

  # A renewal dagger repeats the one calculated damage twice.
  defp hit_divisions(caster, definition, level) do
    if GameMode.mode() == :renewal and weapon_type(caster) == :dagger,
      do: 2,
      else: Definition.hit_count_at_level(definition, level)
  end

  defp break_hiding(%PlayerState{character_id: caster_id}),
    do: StatusInterpreter.remove_status(:player, caster_id, :sc_hiding)

  defp break_hiding(%MobState{instance_id: caster_id}),
    do: StatusInterpreter.remove_status(:mob, caster_id, :sc_hiding)

  # Renewal moves the caster to the cell one step beyond the target, along the
  # direction from the caster to it, before the attack. The cell must be
  # walkable and reachable in a straight line; otherwise the skill fails.
  defp slip_destination(%{map_name: map_name, x: x, y: y} = caster, %{x: target_x, y: target_y})
       when is_binary(map_name) do
    {dx, dy} = beyond_step(target_x - x, target_y - y)

    case ForcedMovement.plan(caster, target_x + dx, target_y + dy, path: :line) do
      {:ok, _directive} -> {:ok, {target_x + dx, target_y + dy}}
      {:error, _unreachable} -> {:error, :invalid_destination}
    end
  end

  defp slip_destination(_caster, _target), do: {:error, :invalid_destination}

  # A player moves when the cast commits, then ends Hiding and strikes from
  # the landed cell; a monster lands within its cast, then ends Hiding and
  # strikes from the landed cell at once.
  defp slip(%PlayerState{} = caster, {x, y}, payload) do
    directive = %ForcedMovement{
      map_name: caster.map_name,
      x: x,
      y: y,
      then: [{:end_status, :sc_hiding}, {:call, __MODULE__, payload}],
      fail_on_warp: true
    }

    {:ok, PlayerState.put_pending_forced_movement(caster, directive)}
  end

  defp slip(%MobState{} = caster, {x, y}, payload) do
    landed = MovementHandler.relocate(caster, x, y)
    break_hiding(landed)
    with :ok <- strike(landed, payload), do: {:ok, landed}
  end

  # The unit step of the 8-way direction of `{dx, dy}`, quadrant by quadrant:
  # straight along an axis about three times the other, diagonal otherwise.
  # Toward the east an exact 3:1 counts as straight horizontally and diagonal
  # vertically; toward the west, the reverse. A caster on the target's own cell
  # steps east.
  defp beyond_step(dx, dy) do
    cond do
      dx == 0 and dy == 0 -> {1, 0}
      dx >= 0 and dy >= 0 -> pick(dx >= dy * 3, dx * 3 < dy, {1, 0}, {0, 1}, {1, 1})
      dx >= 0 -> pick(dx >= -dy * 3, dx * 3 < -dy, {1, 0}, {0, -1}, {1, -1})
      dy <= 0 -> pick(dx * 3 >= dy, dx < dy * 3, {0, -1}, {-1, 0}, {-1, -1})
      true -> pick(-dx * 3 <= dy, -dx > dy * 3, {0, 1}, {-1, 0}, {-1, 1})
    end
  end

  defp pick(true, _second?, first, _second, _diagonal), do: first
  defp pick(false, true, _first, second, _diagonal), do: second
  defp pick(false, false, _first, _second, diagonal), do: diagonal

  @doc """
  Returns Back Stab's weapon ratio: the base 100 plus 200 plus 40 per level,
  with a bow halving the skill's own part.
  """
  @spec backstab_ratio(PlayerState.t() | MobState.t(), pos_integer()) :: pos_integer()
  def backstab_ratio(caster, level) do
    bonus = 200 + 40 * level
    100 + if weapon_type(caster) == :bow, do: div(bonus, 2), else: bonus
  end

  defp weapon_type(%PlayerState{stats: %{equipment: equipment}}),
    do: Stats.weapon_type(equipment)

  defp weapon_type(_caster), do: nil

  defp apply_stun(caster, target_type, target_id, level) do
    {source_type, caster_id} = caster_ref(caster)

    _ =
      StatusInterpreter.apply_status(target_type, target_id, :sc_stun,
        val1: level,
        duration: 4_500,
        success_rate: 5 + 2 * level,
        caster_id: caster_id,
        source_type: source_type
      )

    :ok
  end

  defp caster_ref(%PlayerState{character_id: caster_id}), do: {:player, caster_id}
  defp caster_ref(%MobState{instance_id: caster_id}), do: {:mob, caster_id}

  defp unit_id({_unit_type, unit_id}), do: unit_id
  defp unit_id(unit_id), do: unit_id
end
