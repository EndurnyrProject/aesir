defmodule Aesir.ZoneServer.Gm.Command do
  @moduledoc """
  Behaviour for GM commands (what the player types after `@`).

  Each command is an isolated module implementing this behaviour and registered
  in the `Dispatcher` registry. The dispatcher handles parsing, permission
  gating and feedback. A command may return `:ok` to send its own reply.
  """

  @type ctx :: %{
          optional(:request_id) => String.t(),
          optional(:issuer_group) => Aesir.ZoneServer.Gm.Groups.t(),
          optional(:raw_args) => String.t(),
          optional(:report_target) => boolean(),
          game_state: Aesir.ZoneServer.Unit.Player.PlayerState.t(),
          connection_pid: pid()
        }

  @callback name() :: String.t()
  @callback scope([String.t()]) :: :command | :char_command
  @optional_callbacks scope: 1
  @type reply :: :ok | {:ok, String.t()} | {:error, String.t()}
  @type result :: reply() | {:target, integer(), reply()}
  @callback execute(args :: [String.t()], ctx()) :: result()
end
