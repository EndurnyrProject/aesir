defmodule Aesir.ZoneServer.Mmo.Skills.Sage.SaMagicrodTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup do
    stub(Aesir.ZoneServer.Unit.Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet ->
      :ok
    end)

    :ok
  end

  import Mimic

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaMagicrod
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @caster %PlayerState{character_id: 1000}

  defp definition do
    {:ok, definition} = Catalog.by_id(276)
    definition
  end

  describe "definition" do
    # rAthena skill_db.yml:7708-7718 Duration1 = 400/600/800/1000/1200, i.e.
    # 400 + 200 * (level - 1) — sub-second up to level 3.
    test "is sub-second at low levels: duration is 400 + 200 * (level - 1) ms" do
      for level <- 1..5 do
        assert Enum.at(definition().duration, level - 1) == 400 + 200 * (level - 1)
      end
    end

    @tag game_mode: :renewal
    test "casts instantly with a 1s after-cast delay" do
      assert %{cast_time: [], fixed_cast_time: [], after_cast_delay: [1_000 | _]} = definition()
    end

    @tag game_mode: :pre_renewal
    test "classic has no delay after the cast" do
      assert %{cast_time: [], fixed_cast_time: [], after_cast_delay: []} = definition()
    end
  end

  describe "cast/4" do
    test "applies sc_magicrod carrying val2 = 20 * level and the level's duration" do
      expect(StatusInterpreter, :apply_status, fn :player, 1000, :sc_magicrod, params ->
        assert params[:val1] == 3
        assert params[:val2] == 60
        assert params[:duration] == 800
        assert params[:caster_id] == 1000
        :ok
      end)

      assert {:ok, @caster} = SaMagicrod.cast(@caster, :self, 3, definition())
    end

    test "keeps the cast when the status is refused" do
      stub(StatusInterpreter, :apply_status, fn _, _, _, _ -> {:error, :already_active} end)

      assert {:ok, @caster} = SaMagicrod.cast(@caster, :self, 1, definition())
    end
  end
end
