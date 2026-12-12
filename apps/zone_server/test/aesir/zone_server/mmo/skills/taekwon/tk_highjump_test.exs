defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkHighjumpTest do
  @moduledoc """
  Taekwon Jump (TK_HIGHJUMP): where the facing jump lands, what keeps the
  caster in place, the map restriction and its exceptions, both modes' cast
  time, and the move a player and a monster make.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillEffect
  alias Aesir.TestMob
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkHighjump
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  @map "tkjump"
  @taekwon 4046
  @east 6
  @southwest 3
  @north 0

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 40, 40)})
    :ok
  end

  describe "the landing" do
    test "is 2 cells per level ahead, and 4 / 3 per level truncated on a diagonal" do
      for {level, straight, diagonal} <- [{1, 2, 1}, {2, 4, 2}, {3, 6, 4}, {4, 8, 5}, {5, 10, 6}] do
        assert landing(jumper(dir: @east), level) == {20 + straight, 20}
        assert landing(jumper(dir: @north), level) == {20, 20 + straight}
        assert landing(jumper(dir: @southwest), level) == {20 - diagonal, 20 - diagonal}
      end
    end

    test "is reached without a path, over a wall in between" do
      for x <- 21..23, do: wall(x, 20)

      {:ok, jumped} = TkHighjump.cast(jumper(dir: @east), :self, 2, TkHighjump.definition())

      assert %ForcedMovement{x: 24, y: 20, checkpath: false, then: []} =
               jumped.pending_forced_movement
    end

    test "a wall, a player, a monster or a shown NPC on the landing or the next cell keeps the caster, paid" do
      for blocker <- [:wall, :player, :mob, :npc], cell <- [{24, 20}, {25, 20}] do
        player = jumper(dir: @east)
        block(blocker, cell)

        assert {:ok, stayed} = Interpreter.complete_cast(player, 426, 2, :self)

        assert stayed.pending_forced_movement == nil, "#{blocker} on #{inspect(cell)}"
        assert stayed.stats.current_state.sp == player.stats.current_state.sp - 50
        unblock(blocker, cell)
      end
    end

    test "the next cell past the landing must lie inside the map's walkable bounds" do
      assert landing(jumper(dir: @east, x: 30), 4) == {30, 20}
      assert landing(jumper(dir: @east, x: 29), 4) == {37, 20}
    end
  end

  describe "the map restriction" do
    test "a noteleport map keeps the caster in place, still paid" do
      :ok = MapFlags.set_runtime(@map, :noteleport, true)
      player = jumper(dir: @east)

      assert {:ok, stayed} = Interpreter.complete_cast(player, 426, 1, :self)

      assert stayed.pending_forced_movement == nil
      assert stayed.stats.current_state.sp == player.stats.current_state.sp - 50
    end

    test "a noteleport refusal still shows the jump at its level, succeeded" do
      test_pid = self()

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:broadcast, packet})
        :ok
      end)

      :ok = MapFlags.set_runtime(@map, :noteleport, true)
      player = jumper(dir: @east)
      id = player.character_id

      assert {:ok, stayed} = Interpreter.complete_cast(player, 426, 3, :self)

      assert {stayed.x, stayed.y, stayed.pending_forced_movement} == {20, 20, nil}

      assert_received {:broadcast,
                       %SkillEffect{skill_id: 426, src_id: ^id, target_id: ^id} = effect}

      assert %{level: 3, result: 1} = effect
      refute_received {:broadcast, %SkillEffect{}}
    end

    test "a castle outside the siege is no exception" do
      :ok = MapFlags.set_runtime(@map, :noteleport, true)
      :ok = MapFlags.set_runtime(@map, :gvg_castle, true)

      assert landing(jumper(dir: @east), 1) == {20, 20}
    end

    test "a battleground or GvG map lets the caster jump despite noteleport" do
      :ok = MapFlags.set_runtime(@map, :noteleport, true)

      for flag <- [:battleground, :gvg] do
        :ok = MapFlags.set_runtime(@map, flag, true)
        assert landing(jumper(dir: @east), 1) == {22, 20}, "#{flag}"
        :ok = MapFlags.set_runtime(@map, flag, false)
      end
    end
  end

  describe "the cast" do
    @tag game_mode: :renewal
    test "a renewal jump casts its level's fixed time plus the DEX-scaled variable time" do
      # DEX 7 (1 + 6 job bonus), INT 1:
      # 2500 * (1 - sqrt((2 * 7 + 1) / 530)) truncated, plus 2500 fixed.
      assert {:casting, _caster, %{fixed: 2_500, total: 4_579}} =
               Interpreter.begin_cast(jumper(dir: @east), 426, 1, :self)
    end

    @tag game_mode: :pre_renewal
    test "a classic jump casts its level's time scaled by DEX" do
      # 5000 * (150 - 7 DEX) / 150, DEX 1 plus the 6 job bonus.
      assert {:casting, _caster, %{fixed: 0, total: 4_766}} =
               Interpreter.begin_cast(jumper(dir: @east), 426, 1, :self)
    end

    test "a player lands over a wall as its cast completes" do
      stub(CharacterPersistence, :update_character, fn _id, _attrs, _opts -> {:ok, %{}} end)
      for x <- 21..23, do: wall(x, 20)
      player = jumper(dir: @east)
      session = build(:session_state, game_state: player)

      {:noreply, casting} = SkillHandler.handle_use_skill(session, 426, 2, player.character_id)

      {:noreply, done} =
        SkillHandler.handle_cast_complete(casting, casting.game_state.casting.token)

      assert {done.game_state.x, done.game_state.y, done.game_state.dir} == {24, 20, @east}
      assert done.game_state.stats.current_state.sp == player.stats.current_state.sp - 50
      assert SpatialIndex.get_unit_position(:player, player.character_id) == {:ok, {24, 20, @map}}
    end

    test "a monster lands within its own cast and drops its attack" do
      target = {:player, 77_001}

      mob =
        build(:mob_state,
          map_name: @map,
          x: 20,
          y: 20,
          dir: @east,
          attack_target: target,
          attack_timer_at: 123
        )
        |> TestMob.publish()

      :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
      :ok = SpatialIndex.add_unit(:mob, mob.instance_id, 20, 20, @map)

      assert {:ok, landed} = TkHighjump.cast(mob, :self, 2, TkHighjump.definition())

      assert {landed.x, landed.y, landed.dir} == {24, 20, @east}
      assert {landed.attack_target, landed.attack_timer_at} == {nil, nil}
      assert SpatialIndex.get_unit_position(:mob, mob.instance_id) == {:ok, {24, 20, @map}}
      refute_received {:"$gen_cast", _request}
    end
  end

  defp landing(player, level) do
    {:ok, jumped} = TkHighjump.cast(player, :self, level, TkHighjump.definition())

    case jumped.pending_forced_movement do
      %ForcedMovement{x: x, y: y} -> {x, y}
      nil -> {jumped.x, jumped.y}
    end
  end

  defp jumper(opts) do
    player =
      build(:player_state,
        map_name: @map,
        x: Keyword.get(opts, :x, 20),
        y: 20,
        dir: Keyword.fetch!(opts, :dir),
        stats: %{
          combat_stats: %CombatStats{hit: 1},
          base_stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
          progression: %{
            base_level: 99,
            job_level: 50,
            job_id: @taekwon,
            learned_skills: %{426 => 5}
          }
        }
      )

    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, @map)
    player
  end

  defp block(:wall, {x, y}), do: wall(x, y)

  defp block(:player, {x, y}) do
    other = build(:player_state, map_name: @map, x: x, y: y)
    :ok = SpatialIndex.add_player(other.character_id, x, y, @map)
  end

  defp block(:mob, {x, y}) do
    mob = build(:mob_state, x: x, y: y, map_name: @map) |> TestMob.publish()
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, x, y, @map)
  end

  defp block(:npc, {x, y}) do
    placement = build(:npc_placement, map: @map, x: x, y: y)

    stub(NpcRegistry, :entries_at, fn
      @map, ^x, ^y -> [{__MODULE__, placement}]
      _map, _x, _y -> []
    end)
  end

  defp unblock(:wall, _cell),
    do: :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 40, 40)})

  defp unblock(:npc, _cell), do: stub(NpcRegistry, :entries_at, fn _map, _x, _y -> [] end)

  defp unblock(_unit, {x, y}) do
    Enum.each(SpatialIndex.units_in_cell(@map, x, y), fn {type, id} ->
      SpatialIndex.remove_unit(type, id)
    end)
  end

  defp wall(x, y) do
    [{@map, map}] = :ets.lookup(EtsTable.table_for(:map_cache), @map)

    :ets.insert(
      EtsTable.table_for(:map_cache),
      {@map, MapData.set_cell(map, x, y, GatType.wall())}
    )
  end
end
