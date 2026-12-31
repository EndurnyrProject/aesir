defmodule Aesir.ZoneServer.Gm.Commands.RecallAll do
  @moduledoc "Recalls one snapshot of online players to the issuer's original cell."
  @behaviour Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.Movement
  alias Aesir.ZoneServer.Gm.Operation
  alias Aesir.ZoneServer.Unit.Player.Directory

  @impl true
  def name, do: "recallall"
  @impl true
  def execute(_args, %{game_state: player, issuer_group: group} = ctx) do
    destination = {player.map_name, player.x, player.y}
    account = player.account_id
    Operation.start(ctx, name(), fn -> recall(account, group, destination) end)
  end

  defp recall(account, group, {map, _, _} = destination) do
    case Movement.permitted(group, map, :nowarpto) do
      :ok ->
        targets =
          Directory.list()
          |> Enum.reject(&(&1.account_id == account))
          |> Enum.uniq_by(& &1.char_id)

        Task.Supervisor.async_stream_nolink(
          Aesir.ZoneServer.TaskSupervisor,
          targets,
          &Movement.move(:recall, &1, group, destination),
          ordered: false,
          max_concurrency: 16,
          on_timeout: :kill_task
        )
        |> Enum.frequencies_by(&outcome/1)
        |> summary()

      {:error, reason} ->
        {:error, "Recall failed: #{reason}."}
    end
  end

  defp outcome({:ok, :moved}), do: :moved

  defp outcome({:ok, {:error, reason}}) when reason in [:nowarp, :nowarpto, :higher_rank],
    do: :restricted

  defp outcome({:ok, {:error, reason}}) when reason in [:not_online, :same_cell], do: :skipped
  defp outcome({:ok, {:error, _}}), do: :failed
  defp outcome(_), do: :unconfirmed

  defp summary(counts) do
    counts = Map.merge(%{moved: 0, restricted: 0, skipped: 0, failed: 0, unconfirmed: 0}, counts)
    status = if counts.unconfirmed + counts.failed > 0, do: :error, else: :ok

    {status,
     "Moved: #{counts.moved}, restricted: #{counts.restricted}, skipped: #{counts.skipped}, failed: #{counts.failed}, unconfirmed: #{counts.unconfirmed}"}
  end
end
