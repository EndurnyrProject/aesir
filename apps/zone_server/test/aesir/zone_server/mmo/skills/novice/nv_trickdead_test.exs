defmodule Aesir.ZoneServer.Mmo.Skills.Novice.NvTrickdeadTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Novice.NvTrickdead
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    :ok
  end

  test "cast/4 applies SC_TRICKDEAD on first cast" do
    {:ok, definition} = Catalog.by_id(143)
    caster = struct(PlayerState, character_id: 5000)

    expect(StatusInterpreter, :toggle_status, fn :player, 5000, :sc_trickdead, [] ->
      {:ok, :applied}
    end)

    assert {:ok, ^caster} = NvTrickdead.cast(caster, :self, 1, definition)
  end

  test "cast/4 removes SC_TRICKDEAD on second cast" do
    {:ok, definition} = Catalog.by_id(143)
    caster = struct(PlayerState, character_id: 5000)

    expect(StatusInterpreter, :toggle_status, fn :player, 5000, :sc_trickdead, [] ->
      {:ok, :removed}
    end)

    assert {:ok, ^caster} = NvTrickdead.cast(caster, :self, 1, definition)
  end

  test "cast/4 keeps the cast when toggle_status refuses" do
    {:ok, definition} = Catalog.by_id(143)
    caster = struct(PlayerState, character_id: 5000)

    expect(StatusInterpreter, :toggle_status, fn :player, 5000, :sc_trickdead, [] ->
      {:error, :immune}
    end)

    assert {:ok, ^caster} = NvTrickdead.cast(caster, :self, 1, definition)
  end
end
