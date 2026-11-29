defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjTatamigaeshiTest do
  use ExUnit.Case, async: true

  import Mimic
  import Aesir.ZoneServer.TrapTestHelper

  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjTatamigaeshi
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  setup :set_mimic_from_context

  @caster_id 1_000

  defp group(level) do
    %Group{
      group_id: 1,
      skill_id: 527,
      skill_name: :nj_tatamigaeshi,
      level: level,
      caster_id: @caster_id,
      caster_type: :player,
      map_name: "prontera",
      center: {50, 50},
      origin: {50, 50},
      state: %{}
    }
  end

  @tag game_mode: :renewal
  test "renewal doubles the running ratio plus 10 per level" do
    {:running, ratio} = NjTatamigaeshi.skill_ratio(5)
    assert ratio.(100) == 300
    assert ratio.(130) == 360
  end

  @tag game_mode: :pre_renewal
  test "pre-renewal adds 10 per level to the running ratio" do
    {:running, ratio} = NjTatamigaeshi.skill_ratio(5)
    assert ratio.(100) == 150
  end

  test "the plus has arms of 1, 2 and 3 cells at levels 1, 2-3 and 4-5, without the centre" do
    assert {:ok, %{cells: cells}} = NjTatamigaeshi.on_place(group(1))
    assert Enum.sort(cells) == [{49, 50}, {50, 49}, {50, 51}, {51, 50}]

    assert Enum.map([2, 3, 4, 5], fn level ->
             {:ok, %{cells: cells}} = NjTatamigaeshi.on_place(group(level))
             length(cells)
           end) == [8, 8, 12, 12]
  end

  describe "placement" do
    test "a placed plus starts Improvised Defense on the caster for 3000 ms" do
      caster = player(@caster_id)
      test_pid = self()
      stub(Unit, :place, fn ^caster, :nj_tatamigaeshi, 5, {50, 50} -> {:ok, group(5)} end)

      stub(StatusInterpreter, :apply_status, fn :player, @caster_id, :sc_tatamigaeshi, params ->
        send(test_pid, {:status, params})
        :ok
      end)

      assert {:ok, ^caster} =
               NjTatamigaeshi.cast(caster, :self, 5, NjTatamigaeshi.definition())

      assert_received {:status, params}
      assert params[:val1] == 5
      assert params[:duration] == 3_000
    end

    test "every cell refused or swept by Land Protector keeps the cast paid and starts no status" do
      caster = player(@caster_id)
      reject(StatusInterpreter, :apply_status, 4)

      for reason <- [:no_walkable_cells, :land_protector] do
        stub(Unit, :place, fn _caster, :nj_tatamigaeshi, 1, _cell -> {:error, reason} end)

        assert {:ok, ^caster} =
                 NjTatamigaeshi.cast(caster, :self, 1, NjTatamigaeshi.definition())
      end
    end

    test "an unpaid placement refusal fails the cast" do
      stub(Unit, :place, fn _caster, :nj_tatamigaeshi, 1, _cell -> {:error, :max_units} end)

      assert {:error, :max_units} =
               NjTatamigaeshi.cast(player(@caster_id), :self, 1, NjTatamigaeshi.definition())
    end
  end
end
