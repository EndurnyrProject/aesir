defmodule Aesir.ZoneServer.Unit.Pet.Clock do
  @moduledoc "Generation-stamped timers for the owner's pet."

  alias Aesir.ZoneServer.Unit.Player.SessionTimers

  @doc "Arms a pet timer in the current process."
  @spec arm(non_neg_integer(), atom(), non_neg_integer()) :: reference()
  def arm(delay_ms, event, generation) do
    SessionTimers.start_timer(delay_ms, {:pet, {event, generation}})
  end

  @doc "Cancels a pet timer when present."
  @spec cancel(reference() | nil) :: :ok
  def cancel(nil), do: :ok

  def cancel(ref) when is_reference(ref) do
    SessionTimers.cancel(ref)
    :ok
  end
end
