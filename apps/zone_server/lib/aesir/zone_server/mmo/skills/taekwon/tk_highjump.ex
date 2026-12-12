defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkHighjump do
  @moduledoc """
  Taekwon Jump (TK_HIGHJUMP) moves the caster ahead in the direction it faces.

  The landing is 2 cells per level ahead on a straight facing, and on a
  diagonal `4 * level / 3` cells on each axis, truncated (1, 2, 4, 5 and 6).
  The caster lands only when the landing and the next cell past it in the same
  direction are both walkable map cells holding no player, monster or shown
  NPC. Nothing in between is checked, so the jump clears walls. The move is an
  unchecked instant move: it stops the caster's walk and attack, and a player
  runs the landing cell's touch and warps.

  On a `noteleport` map other than a battleground or GvG map, or when either
  cell fails, the caster stays where it stands. Every outcome shows the skill
  and spends the 50 SP.

  Renewal: 2.5, 2, 1.5, 1 and 0.5 s of variable cast plus as much fixed cast
  at levels 1 to 5. Pre-renewal: 5, 4, 3, 2 and 1 s of cast. Damage does not
  interrupt the cast in either mode.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 426,
    name: :tk_highjump,
    shows_own_effect: true,
    requires: [],
    display_name: "Taekwon Jump",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    sp_cost: List.duplicate(50, 5),
    cast_time: [
      renewal: [2_500, 2_000, 1_500, 1_000, 500],
      pre_renewal: [5_000, 4_000, 3_000, 2_000, 1_000]
    ],
    fixed_cast_time: [renewal: [2_500, 2_000, 1_500, 1_000, 500], pre_renewal: []],
    cast_cancel: false

  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  def cast(%{map_name: map_name, x: x, y: y, dir: dir} = caster, _target, level, definition) do
    Effect.show(caster, :self, level, definition)
    {dx, dy} = Geometry.facing_delta(dir)
    reach = reach(dir, level)
    landing = {x + dx * reach, y + dy * reach}
    following = {elem(landing, 0) + dx, elem(landing, 1) + dy}

    if allowed?(map_name) and clear?(map_name, landing) and clear?(map_name, following),
      do: {:ok, jump(caster, landing)},
      else: {:ok, caster}
  end

  # An odd direction is a diagonal. The signed division truncates toward zero,
  # so a negative axis covers as many cells as a positive one.
  defp reach(dir, level) when rem(dir, 2) == 1, do: div(level * 4, 3)
  defp reach(_dir, level), do: level * 2

  defp allowed?(map_name) do
    not MapFlags.get(map_name, :noteleport) or MapFlags.get(map_name, :battleground) or
      MapFlags.gvg?(map_name)
  end

  defp clear?(map_name, {x, y}),
    do: Cell.traversable?(map_name, x, y) and not TaekwonRunning.occupied?(map_name, x, y)

  # A player lands when the cast commits; a monster casts in its own session,
  # so it lands within the cast.
  defp jump(%PlayerState{} = caster, {x, y}) do
    {:ok, directive} = ForcedMovement.plan(caster, x, y, path: :none)
    PlayerState.put_pending_forced_movement(caster, directive)
  end

  defp jump(%MobState{} = caster, {x, y}), do: MovementHandler.relocate(caster, x, y)
end
