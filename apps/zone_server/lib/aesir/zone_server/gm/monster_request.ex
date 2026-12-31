defmodule Aesir.ZoneServer.Gm.MonsterRequest do
  @moduledoc "Resolves the monster and bounds the request before any spawn attempts."
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs

  @doc "Scans the command tail and returns the monster id, display name, quantity and radius."
  @spec parse(String.t(), non_neg_integer()) ::
          {:ok, {pos_integer(), String.t(), pos_integer(), pos_integer()}}
          | {:error, :usage | :unknown | :emperium}
  def parse(text, limit) do
    with {key, display, number} <- scan(String.trim_leading(text)),
         id when id not in [0, 1288] <- resolve(key) do
      count = if limit == 0, do: number, else: min(number, limit)
      {:ok, {id, display, count, trunc(:math.sqrt(count)) + 2}}
    else
      nil -> {:error, :usage}
      0 -> {:error, :unknown}
      1288 -> {:error, :emperium}
    end
  end

  # The first two successful fields decide the form. Field widths count bytes.
  @forms [
    ~r/^"(?<display>[^"]{1,23})"\s*(?<key>\S{1,23}+)\s*(?<count>[+-]?\d{1,11})?/,
    ~r/^(?<key>\S{1,23}+)\s*"(?<display>[^"]{1,23})(?:"\s*(?<count>[+-]?\d{1,11}))?/,
    ~r/^(?<key>\S{1,23}+)\s*(?<count>(?:[+-]\d{1,10}+|\d{1,11}+))\s*(?<display>\S{0,23})/,
    ~r/^(?<display>\S{1,23}+)\s*(?<key>\S{1,23}+)\s*(?<count>[+-]?\d{1,11})?/,
    ~r/^(?<key>\S{1,23})/
  ]

  defp scan(text) do
    case Enum.find_value(@forms, &Regex.named_captures(&1, text)) do
      nil ->
        nil

      fields ->
        display = Map.get(fields, "display", "")

        number =
          case Integer.parse(Map.get(fields, "count", "")) do
            {n, _} when n > 0 -> n
            _ -> 1
          end

        {fields["key"], if(display == "", do: "--ja--", else: display), number}
    end
  end

  defp resolve(key) do
    name = String.downcase(key, :ascii)

    Enum.find_value(Mobs.all(), fn mob ->
      if String.downcase(mob.aegis_name, :ascii) == name, do: mob.id
    end) || lookup(key)
  end

  defp lookup(key) do
    with {id, ""} when id not in 3999..20_020 <- Integer.parse(key),
         {:ok, _} <- Mobs.by_id(id) do
      id
    else
      _ -> Mobs.search_name(key)
    end
  end
end
