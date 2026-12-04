defmodule Aesir.ZoneServer.DelayedHitTestHelper do
  @moduledoc """
  Opts a test out of delayed hit delivery, so every hit lands as soon as it is
  calculated. Use as `setup :disable_delay` after `setup :set_mimic_from_context`;
  a session the test starts also needs `Mimic.allow(Config, self(), pid)`.
  """

  alias Aesir.ZoneServer.Config

  @doc "Stubs the delay setting off for the test and the processes it spawns."
  @spec disable_delay(map()) :: :ok
  def disable_delay(_context) do
    Mimic.stub(Config, :delay_battle_damage?, fn -> false end)
    :ok
  end
end
