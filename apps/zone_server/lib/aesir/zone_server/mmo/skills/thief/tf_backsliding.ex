defmodule Aesir.ZoneServer.Mmo.Skills.Thief.TfBacksliding do
  @moduledoc """
  Back Slide (TF_BACKSLIDING). Blows the caster 5 cells backward, no damage.

  In both modes the caster spends 7 SP to slide away from the cell directly
  ahead. Siege and battleground restrictions and no-knockback gear do not
  prevent the slide. Walls and a pre-renewal Basilica still stop it.

  Before sliding, a caster that does not already show endure becomes
  unstoppable by damage for 200 ms. The effect shows around the cell the caster
  slides to; its own session moves it there when it handles the queued push.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 150,
    name: :tf_backsliding,
    requires: [:player_state],
    display_name: "Back Slide",
    max_level: 1,
    target_type: :self,
    knockback: 5,
    sp_cost: [7],
    quest_skill: true,
    quest_owner_job: :thief

  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Combat.Endure
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Effect

  @behaviour Active

  @endure_ms 200

  @impl Active
  def cast(%{character_id: caster_id, x: x, y: y, dir: dir} = caster, :self, level, definition) do
    unless Endure.endure?(:player, caster_id, caster, true),
      do: Endure.put_tick(:player, caster_id, @endure_ms)

    {dx, dy} = Geometry.facing_delta(dir)

    opts = [offensive: false, ignore_knockback_gear: true]

    landed =
      case Knockback.knockback(:player, caster_id, x + dx, y + dy, definition.knockback, opts) do
        {:ok, {landed_x, landed_y}} -> %{caster | x: landed_x, y: landed_y}
        {:error, _reason} -> caster
      end

    Effect.show(landed, :self, level, definition)
    {:ok, caster}
  end
end
