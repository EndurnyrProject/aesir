defmodule Aesir.ZoneServer.Unit.Player.Relay do
  @moduledoc """
  A former player session. Keeps the source-time export until the next
  session confirms that it has taken responsibility for logout.
  """
  use TypedStruct

  require Logger

  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @interval 30_000

  typedstruct enforce: true do
    field :character_id, pos_integer()
    field :last_message_at, integer()
    field :reclaim, reference()
    field :target, pid()
    field :target_ref, reference()
    field :pending, Handoff.Export.t() | nil
  end

  @spec new(pid(), Handoff.Export.t()) :: t()
  def new(target, export) do
    %__MODULE__{
      character_id: export.session.game_state.character_id,
      target: target,
      target_ref: Process.monitor(target),
      pending: export,
      last_message_at: now(),
      reclaim: schedule()
    }
  end

  @doc "The caller still monitors this process, but the reply goes straight to the caller."
  @spec forward_call(term(), GenServer.from(), t()) ::
          {:noreply, t()} | {:reply, {:error, :handoff_failed}, t()}
  def forward_call({:handoff_export, _}, _from, relay),
    do: {:reply, {:error, :handoff_failed}, relay}

  def forward_call(request, from, relay), do: forward_info({:"$gen_call", from, request}, relay)

  @spec forward_cast(term(), t()) :: {:noreply, t()}
  def forward_cast(:handoff_confirmed, %{pending: nil} = relay), do: {:noreply, relay}

  def forward_cast(:handoff_confirmed, %{pending: export} = relay) do
    Handoff.record_end(export.session.handoff, :confirmed)
    UnitRegistry.drop_exported(self())
    {:noreply, %{relay | pending: nil}}
  end

  # A block's time means something only with the node it was read on. The sender
  # was on this node: a block an older relay passed on names its node already.
  def forward_cast({:combat, {:tumble_block, attacker, at}}, relay) when is_integer(at) do
    block = {:combat, {:tumble_block, attacker, {at, node()}}}
    forward_info({:"$gen_cast", block}, relay)
  end

  def forward_cast(request, relay), do: forward_info({:"$gen_cast", request}, relay)

  @spec forward_info(term(), t()) :: {:noreply, t()} | {:stop, term(), t() | SessionState.t()}
  def forward_info(
        {:DOWN, ref, :process, target, reason},
        %{target_ref: ref, target: target} = relay
      ) do
    case relay.pending do
      nil ->
        {:stop, reason, relay}

      export ->
        take_back(export, reason, relay)
    end
  end

  def forward_info({SessionTimers, handle} = timer, %{reclaim: handle} = relay) do
    SessionTimers.dispatch(timer)

    if is_nil(relay.pending) and now() - relay.last_message_at >= @interval and unused?() do
      {:stop, :normal, relay}
    else
      {:noreply, %{relay | reclaim: schedule()}}
    end
  end

  # Input queued behind export belongs to the old connection, even MapLoaded.
  def forward_info({:message, _}, relay), do: {:noreply, relay}
  def forward_info({:message, _, _}, relay), do: {:noreply, relay}

  def forward_info(message, relay) do
    send(relay.target, message)
    {:noreply, %{relay | last_message_at: now()}}
  end

  defp schedule, do: SessionTimers.send_after(:reclaim, @interval)
  defp now, do: System.monotonic_time(:millisecond)

  # A message still queued behind the check counts as traffic.
  defp unused? do
    info = Process.info(self(), [:message_queue_len, :monitored_by, :links])

    info[:message_queue_len] == 0 and info[:monitored_by] == [] and
      info[:links] -- [Process.whereis(PlayerSupervisor)] == []
  end

  # Only on a failed arrival: stop with a session so the ordinary logout runs once.
  # The identity comes first. A session that took it since is now the writer, so
  # neither its rows on this node nor its saves may be touched.
  defp take_back(export, reason, relay) do
    player = %{export.session.game_state | process_pid: self()}

    case Directory.take_back(player, relay.target) do
      {:ok, _entry} ->
        session = restore_for_logout(export, player)
        terminate(relay)
        {:stop, reason, session}

      {:error, :already_online} ->
        Logger.error(
          "Player #{relay.character_id} came online again before its failed move was saved"
        )

        {:stop, reason, relay}
    end
  end

  defp restore_for_logout(%{session: session} = export, player) do
    UnitRegistry.register_player(player, self())
    Enum.each(export.statuses, &StatusStorage.import_unit/1)
    trade = if session.trade, do: %{session.trade | monitor: Process.monitor(session.trade.pid)}
    %{session | game_state: player, connection_pid: self(), trade: trade}
  end

  @doc "Ends the relay's work. A move no session confirmed by then has failed."
  @spec terminate(t()) :: :ok
  def terminate(relay) do
    if relay.pending, do: Handoff.record_end(relay.pending.session.handoff, :failed)
    UnitRegistry.drop_exported(self())
    UnitRegistry.clear_moved(relay.character_id, relay.target)
  end
end
