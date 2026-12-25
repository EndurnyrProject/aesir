defmodule Aesir.ZoneServer.Mmo.Skills.Acolyte.AlTeleportTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlTeleport
  alias Aesir.ZoneServer.Mmo.SkillTree
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @caster %PlayerState{
    character_id: 1001,
    map_name: "morocc",
    x: 155,
    y: 100,
    save_map: "prontera",
    save_x: 150,
    save_y: 190,
    pending_warp: nil
  }

  describe "Acolyte skill tree" do
    test "AL_TELEPORT appears in the Acolyte tree" do
      {:ok, acolyte_id} = AvailableJobs.job_name_to_id(:acolyte)
      tree = SkillTree.tree_for(acolyte_id)
      assert Map.has_key?(tree, 26)
    end
  end

  describe "cast/4 (lv1 — random cell on current map)" do
    test "offers only Random and waits for selection" do
      {:ok, definition} = Catalog.by_id(26)
      stub(Cell, :random_traversable, fn "morocc" -> {:ok, {42, 77}} end)

      assert {:ok, offered} = AlTeleport.cast(@caster, :self, 1, definition)
      assert offered.pending_warp == nil
      assert %{kind: :OPTIONS, entry_ids: [1], labels: ["Random"]} = offered.pending_menu_offer
      assert {:ok, updated} = AlTeleport.on_menu_reply(@caster, %{id: 1, extras: []}, 1)
      assert updated.pending_warp == {"morocc", 42, 77}
    end

    test "a level one item warps directly" do
      stub(Cell, :random_traversable, fn "morocc" -> {:ok, {42, 77}} end)

      assert {:ok, %{pending_warp: {"morocc", 42, 77}, pending_menu_offer: nil}} =
               AlTeleport.cast_with_origin(@caster, :self, 1, AlTeleport.definition(), :item)
    end

    test "degrades gracefully when no walkable cell is found" do
      stub(Cell, :random_traversable, fn "morocc" -> {:error, :no_walkable_cell} end)

      assert {:ok, updated} = AlTeleport.on_menu_reply(@caster, %{id: 1, extras: []}, 1)
      assert updated.pending_warp == nil
    end

    test "degrades gracefully when map is not found" do
      stub(Cell, :random_traversable, fn "morocc" -> {:error, :not_found} end)

      assert {:ok, updated} = AlTeleport.on_menu_reply(@caster, %{id: 1, extras: []}, 1)
      assert updated.pending_warp == nil
    end
  end

  describe "cast/4 (lv2 — warp to save point)" do
    test "stages pending_warp to the caster's save point" do
      {:ok, definition} = Catalog.by_id(26)

      assert {:ok, offered} = AlTeleport.cast(@caster, :self, 2, definition)
      assert offered.pending_warp == nil
      assert %{entry_ids: [1, 2], labels: ["Random", "prontera"]} = offered.pending_menu_offer
      assert {:ok, updated} = AlTeleport.on_menu_reply(@caster, %{id: 2, extras: []}, 2)
      assert updated.pending_warp == {"prontera", 150, 190}
    end
  end

  describe "cast/4 (mob caster)" do
    test "casts a self-teleport to the mob's own session pid" do
      {:ok, definition} = Catalog.by_id(26)
      mob = mob_caster()

      expect(MobSession, :teleport, fn pid ->
        assert pid == mob.process_pid
        :ok
      end)

      assert {:ok, ^mob} = AlTeleport.cast(mob, :self, 1, definition)
    end

    test "lv2 also routes through the mob's session pid" do
      {:ok, definition} = Catalog.by_id(26)
      mob = mob_caster()

      expect(MobSession, :teleport, fn pid ->
        assert pid == mob.process_pid
        :ok
      end)

      assert {:ok, ^mob} = AlTeleport.cast(mob, :self, 2, definition)
    end

    test "matches the executor's adapted unit-self target" do
      {:ok, definition} = Catalog.by_id(26)
      mob = mob_caster()

      expect(MobSession, :teleport, fn pid ->
        assert pid == mob.process_pid
        :ok
      end)

      assert {:ok, ^mob} = AlTeleport.cast(mob, {:unit, mob.instance_id}, 1, definition)
    end
  end

  defp mob_caster do
    %MobState{
      instance_id: 5001,
      mob_id: 1002,
      mob_data: nil,
      spawn_ref: nil,
      x: 50,
      y: 60,
      map_name: "prontera",
      hp: 100,
      sp: 0,
      spawned_at: 0,
      is_dead: false,
      process_pid: self()
    }
    |> Aesir.TestMob.publish(max_hp: 100, max_sp: 0)
  end
end
