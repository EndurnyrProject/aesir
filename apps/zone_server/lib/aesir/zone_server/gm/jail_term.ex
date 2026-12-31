defmodule Aesir.ZoneServer.Gm.JailTerm do
  @moduledoc "Jail sentences in whole minutes of online time."
  alias Aesir.ZoneServer.Gm.Duration

  @indefinite 2_147_483_647
  @max_minutes div(@indefinite, 60)

  @doc "Changes a sentence in minutes. Zero releases the prisoner."
  @spec change(integer() | nil, :jail | :unjail | {:jailfor, integer()}) ::
          {:ok, non_neg_integer()} | {:error, atom()}
  def change(nil, :jail), do: {:ok, @indefinite}
  def change(_, :jail), do: {:error, :already_jailed}
  def change(nil, :unjail), do: {:error, :not_jailed}
  def change(_, :unjail), do: {:ok, 0}
  def change(_, {:jailfor, 0}), do: {:error, :invalid_duration}

  def change(current, {:jailfor, delta}) when current in [nil, @indefinite] do
    if delta in 1..@max_minutes, do: {:ok, delta}, else: {:error, :invalid_duration}
  end

  def change(current, {:jailfor, delta}) do
    total = current + delta
    if total > @max_minutes, do: {:error, :invalid_duration}, else: {:ok, max(0, total)}
  end

  @doc "Projects a release in server local time, assuming uninterrupted play."
  @spec notice(integer() | nil, NaiveDateTime.t()) :: Aesir.ZoneServer.Gm.Command.reply()
  def notice(nil, _now), do: {:error, "You are not in jail."}
  def notice(@indefinite, _now), do: {:ok, "You are jailed indefinitely."}

  def notice(minutes, now) when minutes in 1..@max_minutes do
    release =
      now
      |> NaiveDateTime.add(minutes, :minute)
      |> NaiveDateTime.to_erl()
      |> :calendar.universal_time_to_local_time()
      |> NaiveDateTime.from_erl!()
      |> Calendar.strftime("%Y-%m-%d %H:%M")

    {[y, m, d, h, n], _} =
      Enum.map_reduce([31_556_926, 2_629_743, 86_400, 3600, 60], minutes * 60, fn unit, seconds ->
        {div(seconds, unit), rem(seconds, unit)}
      end)

    {:ok, "Jail time left: #{y}y #{m}mo #{d}d #{h}h #{n}min. Release if online: #{release}."}
  end

  def notice(_, _now), do: {:error, "Your jail time is unknown."}

  @doc "Truncates the signed calendar adjustment after summing all components."
  @spec minutes(String.t(), NaiveDateTime.t()) :: {:ok, integer()} | {:error, :invalid_duration}
  def minutes(token, now) do
    with {:ok, seconds} <- Duration.seconds(token, now),
         minutes when minutes != 0 <- div(seconds, 60) do
      {:ok, minutes}
    else
      _ -> {:error, :invalid_duration}
    end
  end
end
