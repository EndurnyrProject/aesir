defmodule Aesir.ZoneServer.Gm.Duration do
  @moduledoc "Signed time adjustments for moderation commands."

  @range -2_147_483_648..2_147_483_647

  @doc "Computes calendar changes in server local time, keeping the starting UTC offset."
  @spec seconds(String.t(), NaiveDateTime.t()) :: {:ok, integer()} | {:error, :invalid_duration}
  def seconds(token, now) when byte_size(token) <= 255 do
    with {months, seconds} <- scan(token, 0, 0),
         {:ok, days} <- calendar_days(now, months),
         delta when delta in @range <- days * 86_400 + seconds do
      {:ok, delta}
    else
      _ -> {:error, :invalid_duration}
    end
  end

  def seconds(_, _), do: {:error, :invalid_duration}

  defp calendar_days(_, 0), do: {:ok, 0}

  defp calendar_days(now, months) do
    {{year, month, _}, _} = :calendar.universal_time_to_local_time(NaiveDateTime.to_erl(now))
    index = year * 12 + month - 1 + months

    # Moving between month starts carries surplus days instead of clamping the date.
    with {:ok, target} <- Date.new(Integer.floor_div(index, 12), Integer.mod(index, 12) + 1, 1) do
      {:ok, Date.diff(target, Date.new!(year, month, 1))}
    end
  end

  defp scan("", months, seconds), do: {months, seconds}

  defp scan(<<_, rest::binary>> = text, months, seconds) do
    case Integer.parse(text) do
      :error -> scan(rest, months, seconds)
      {0, _} -> scan(rest, months, seconds)
      {n, _} when n not in @range -> :invalid
      {n, "mn" <> tail} -> scan(tail, months, seconds + n * 60)
      {n, "m" <> tail} -> scan(tail, months + n, seconds)
      {n, <<u, tail::binary>>} when u in [?y, ?a] -> scan(tail, months + n * 12, seconds)
      {n, <<u, tail::binary>>} -> scan(tail, months, seconds + n * scale(u))
      {_, ""} -> {months, seconds}
    end
  end

  defp scale(?s), do: 1
  defp scale(?n), do: 60
  defp scale(?h), do: 3600
  defp scale(u) when u in [?d, ?j], do: 86_400
  defp scale(_), do: 0
end
