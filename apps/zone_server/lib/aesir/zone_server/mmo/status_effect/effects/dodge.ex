defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Dodge do
  @moduledoc """
  Tumbling (SC_DODGE), the held stance Tumbling (TK_DODGE) toggles, in both
  modes. It lasts until toggled off or the holder logs out, and survives death.

  It rolls in `absorb_damage/4` as the blocker right after Parrying, before
  the Cicada step, so earlier blockers and a missed attack never reach it. A
  long-range hit, or any hit while the holder runs under Spurt, is blocked 20%
  of the time. Earthquake is the exception: only the first strike of an
  Earthquake field can be blocked (`:earthquake_flag?` on that hit).

  A blocked hit deals nothing and counts as a miss. The holder shows Tumbling.
  Players and monsters arm Flying Kick against the attacker for 2000 ms;
  a seated player stands up first.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_dodge,
    no_dispel: true,
    no_clear_buff: false,
    remove_on_death: false,
    no_save: true,
    icon: :dodge_on

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @tumbling 420
  @earthquake 653
  @chance 20

  @impl true
  def absorb_damage({type, id} = holder, entry, %{damage: damage} = hit, _context) do
    if reachable?(type, id, hit) and :rand.uniform(100) <= @chance do
      tumble(holder, Map.get(hit, :attacker))
      {:ok, 0, entry}
    else
      {:ok, damage, entry}
    end
  end

  defp reachable?(type, id, hit) do
    (Map.get(hit, :is_short) == false or StatusStorage.has_status?(type, id, :sc_spurt)) and
      (Map.get(hit, :skill_id) != @earthquake or Map.get(hit, :earthquake_flag?, false))
  end

  defp tumble({type, id} = holder, attacker) do
    show(holder)

    with true <- type in [:player, :mob],
         {:ok, {_module, _state, pid}} <- UnitRegistry.get_unit(type, id) do
      session = if type == :player, do: PlayerSession, else: MobSession
      session.tumble_block(pid, attacker, System.monotonic_time(:millisecond))
    end
  end

  defp show({type, id}) do
    with {:ok, {x, y, map_name}} <- SpatialIndex.get_unit_position(type, id) do
      Broadcast.to_in_range(map_name, x, y, Config.view_range(), %SkillEffect{
        skill_id: @tumbling,
        level: 1,
        src_id: id,
        target_id: id,
        result: 1
      })
    end
  end
end
