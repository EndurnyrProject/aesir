defmodule Aesir.ZoneServer.Gm.Commands.MonsterIgnore do
  @moduledoc """
  `@monsterignore` (also `@battleignore`) toggles the caller's attack immunity
  for the current session. Level 99 GMs only.
  """
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @impl true
  def name, do: "monsterignore"

  @impl true
  def required_level, do: 99

  @impl true
  def execute(_args, _ctx), do: PlayerSession.toggle_attack_immune(self())
end
