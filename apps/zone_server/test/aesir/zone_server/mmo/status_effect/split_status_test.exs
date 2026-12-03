defmodule Aesir.ZoneServer.Mmo.StatusEffect.SplitStatusTest do
  # Sync: boot-global status storage and unit registry rows per test id.
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup
  import Mimic

  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.SplitStatus
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @holder_id 46_101
  @bct_self 0x010000
  @bct_enemy 0x020000

  setup :setup_ets_tables
  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    holder =
      PlayerStateFixture.build(%{
        character_id: @holder_id,
        map_name: "prontera",
        x: 100,
        y: 100,
        stats: %{
          combat_stats: %CombatStats{},
          progression: %{job_id: 4015, base_level: 99, job_level: 50}
        }
      })

    :ok = UnitRegistry.register_player(holder, self())
    :ok
  end

  describe "script_start/3 for SC_GOSPEL" do
    test "selects the chant, the slow or the sideless status from val4" do
      assert {:ok, :sc_gospel, chant} =
               SplitStatus.script_start(:sc_gospel, @holder_id,
                 val1: 3,
                 val3: 77,
                 val4: @bct_self
               )

      assert chant[:val1] == 3
      assert chant[:val2] == 77
      assert chant[:val3] == 0

      assert {:ok, :sc_gospel_slow, [val1: 1, val4: @bct_enemy]} =
               SplitStatus.script_start(:sc_gospel, @holder_id, val1: 1, val4: @bct_enemy)

      assert {:ok, :sc_gospel_neutral, [val1: 2]} =
               SplitStatus.script_start(:sc_gospel, @holder_id, val1: 2)
    end
  end

  describe "script_start/3 for SC_BASILICA" do
    @tag game_mode: :renewal
    test "starts the renewal buff whatever the values" do
      assert {:ok, :sc_basilica_buff, [val1: 5, val4: @holder_id]} =
               SplitStatus.script_start(:sc_basilica, @holder_id, val1: 5, val4: @holder_id)
    end

    @tag game_mode: :pre_renewal
    test "starts the caster lock when val4 is the holder's own id, the occupant otherwise" do
      assert {:ok, :sc_basilica_caster, lock} =
               SplitStatus.script_start(:sc_basilica, @holder_id,
                 val1: 2,
                 val3: 88,
                 val4: @holder_id
               )

      assert lock[:val2] == 88
      assert lock[:val3] == 0

      assert {:ok, :sc_basilica, [val1: 2, val4: 7]} =
               SplitStatus.script_start(:sc_basilica, @holder_id, val1: 2, val4: 7)
    end
  end

  test "an unsplit status passes through, and members/1 names every variant" do
    assert {:ok, :sc_blessing, [val1: 10]} =
             SplitStatus.script_start(:sc_blessing, @holder_id, val1: 10)

    assert SplitStatus.members(:sc_blessing) == [:sc_blessing]

    assert SplitStatus.members(:sc_gospel) ==
             [:sc_gospel, :sc_gospel_neutral, :sc_gospel_slow]

    assert SplitStatus.members(:sc_basilica) ==
             [:sc_basilica, :sc_basilica_buff, :sc_basilica_caster]
  end

  describe "a unit holds one variant of a split status" do
    test "a new variant replaces a held one of no greater val1" do
      :ok = start(:sc_gospel_slow, val1: 1)
      :ok = start(:sc_gospel_neutral, val1: 1)

      refute held?(:sc_gospel_slow)
      assert held?(:sc_gospel_neutral)
    end

    test "a held variant of greater val1 stays and the start still succeeds" do
      :ok = start(:sc_gospel_neutral, val1: 5)
      :ok = start(:sc_gospel_slow, val1: 1)

      assert held?(:sc_gospel_neutral)
      refute held?(:sc_gospel_slow)
    end

    test "a chanting holder takes no other Gospel" do
      :ok = StatusStorage.apply_status(:player, @holder_id, :sc_gospel, val1: 1)

      assert {:error, _reason} = start(:sc_gospel_neutral, val1: 10)
      assert {:error, _reason} = start(:sc_gospel_slow, val1: 10)
      assert held?(:sc_gospel)
    end

    test "a script's chant replaces a weaker held Gospel and wipes the holder's buffs" do
      :ok = start(:sc_gospel_slow, val1: 1)
      :ok = start(:sc_blessing, val1: 10)

      :ok = start(:sc_gospel, val1: 1)

      assert held?(:sc_gospel)
      refute held?(:sc_gospel_slow)
      refute held?(:sc_blessing)
    end

    @tag game_mode: :pre_renewal
    test "an occupant replacing a caster lock leaves its sanctuary standing" do
      :ok = start(:sc_basilica_caster, val1: 1, val2: 9_201)
      reject(&Unit.destroy_async/1)

      :ok = start(:sc_basilica, val1: 1, val4: 0)

      refute held?(:sc_basilica_caster)
      assert held?(:sc_basilica)
    end

    @tag game_mode: :pre_renewal
    test "a sanctuary's grant never replaces its caster's lock" do
      :ok = start(:sc_basilica_caster, val1: 3, val2: 9_202)

      :ok = start(:sc_basilica, val1: 0, val3: 9_202, val4: @holder_id + 1)

      assert held?(:sc_basilica_caster)
      refute held?(:sc_basilica)
    end
  end

  defp start(status, params) do
    Interpreter.apply_status(
      :player,
      @holder_id,
      status,
      Keyword.merge([duration: 20_000, caster_id: @holder_id], params)
    )
  end

  defp held?(status), do: StatusStorage.has_status?(:player, @holder_id, status)
end
