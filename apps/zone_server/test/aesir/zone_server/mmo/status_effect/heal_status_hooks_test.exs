defmodule Aesir.ZoneServer.Mmo.StatusEffect.HealStatusHooksTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage

  setup :setup_ets_tables

  @id 3100

  test "the heal penalty is Critical Wound's, replaced whole by No Recovery" do
    assert Interpreter.heal_penalty(:player, @id) == 0

    :ok = StatusStorage.apply_status(:player, @id, :sc_criticalwound, val2: 40, duration: 60_000)
    assert Interpreter.heal_penalty(:player, @id) == 40

    :ok = StatusStorage.apply_status(:player, @id, :sc_norecover_state, duration: 60_000)
    assert Interpreter.heal_penalty(:player, @id) == 100
  end

  @tag game_mode: :renewal
  test "renewal Assumptio joins Increase Heal Rate for skill heals only" do
    :ok = StatusStorage.apply_status(:player, @id, :sc_inchealrate, val1: 17, duration: 60_000)
    :ok = StatusStorage.apply_status(:player, @id, :sc_assumptio, val1: 5, duration: 60_000)

    assert Interpreter.received_heal_bonus(:player, @id, :skill) == 27
    assert Interpreter.received_heal_bonus(:player, @id, :item) == 17
  end

  @tag game_mode: :pre_renewal
  test "classic Assumptio adds nothing to heals" do
    :ok = StatusStorage.apply_status(:player, @id, :sc_inchealrate, val1: 17, duration: 60_000)
    :ok = StatusStorage.apply_status(:player, @id, :sc_assumptio, val1: 5, duration: 60_000)

    assert Interpreter.received_heal_bonus(:player, @id, :skill) == 17
  end
end
