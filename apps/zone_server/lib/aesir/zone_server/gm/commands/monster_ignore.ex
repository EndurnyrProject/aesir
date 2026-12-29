defmodule Aesir.ZoneServer.Gm.Commands.MonsterIgnore do
  @moduledoc """
  `@monsterignore` (also `@battleignore`) toggles the caller's attack immunity
  for the current session.
  """
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @impl true
  def name, do: "monsterignore"

  @impl true
  def execute(_args, _ctx), do: PlayerSession.toggle_attack_immune(self())
end
