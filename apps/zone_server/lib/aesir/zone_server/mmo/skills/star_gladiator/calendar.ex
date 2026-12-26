defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.Calendar do
  @moduledoc "Local celestial days for Comfort and Blessing, and the Miracle map restriction."

  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator

  @doc "The server's local date at the time of this action."
  @spec today() :: Date.t()
  def today do
    {date, _time} = :calendar.local_time()
    Date.from_erl!(date)
  end

  @doc "Sun and Moon alternate starting with Moon on January 1. Star overlaps both."
  @spec eligible?(StarGladiator.slot(), Date.t()) :: boolean()
  def eligible?(slot, date) do
    Config.allow_skill_without_day?() or matches?(slot, Date.day_of_year(date))
  end

  defp matches?(:sun, day), do: rem(day, 2) == 0
  defp matches?(:moon, day), do: rem(day, 2) == 1
  defp matches?(:star, day), do: rem(day, 5) == 0

  @doc "Whether attacks on this map can trigger a new Miracle."
  @spec miracle_allowed?(String.t()) :: boolean()
  def miracle_allowed?(map_name), do: not MapFlags.get(map_name, :nosunmoonstarmiracle)
end
