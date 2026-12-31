defmodule Aesir.ZoneServer.Gm.Operation do
  @moduledoc "Runs event work outside the session and returns one private result through its relay."
  require Logger
  alias Aesir.Net.ChatNotice
  alias Aesir.ZoneServer.Gm.Command

  @supervisor Aesir.ZoneServer.TaskSupervisor
  @failed {:error, "Command outcome unknown."}

  @doc "The caller is the validated player session, never a connection or a character lookup."
  @spec start(Command.ctx(), String.t(), (-> {:ok, String.t()} | {:error, String.t()})) ::
          :ok | {:error, String.t()}
  def start(ctx, command, work) do
    issuer = self()
    ref = Map.get(ctx, :request_id)

    case Task.Supervisor.start_child(@supervisor, fn ->
           complete(issuer, command, ref, run(work))
         end) do
      {:ok, _} -> :ok
      _ -> {:error, "Cannot start command."}
    end
  catch
    :exit, _ -> {:error, "Cannot start command."}
  end

  defp run(work) do
    task =
      Task.Supervisor.async_nolink(@supervisor, fn ->
        try do
          work.()
        catch
          _, _ -> @failed
        end
      end)

    case Task.yield(task, 20_000) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      _ -> @failed
    end
  catch
    :exit, _ -> @failed
  end

  defp complete(issuer, command, ref, {outcome, text}) do
    if ref,
      do:
        Logger.info(%{event: :gm_completion, command: command, request_id: ref, outcome: outcome})

    notice = %ChatNotice{kind: if(outcome == :ok, do: :INFO, else: :ERROR), text: text}
    send(issuer, {:send, :world, {:chat_notice, notice}})
  end
end
