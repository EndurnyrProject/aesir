defmodule Aesir.ZoneServer.Gm.Commands.ShowDelay do
  @moduledoc """
  `@showdelay` toggles act delay and cooldown refusal notices, initially off.
  The caller's session replies after applying each toggle.
  """
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @impl true
  def name, do: "showdelay"

  @impl true
  def execute(_args, _ctx), do: PlayerSession.toggle_show_delay(self())
end
