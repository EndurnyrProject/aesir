defmodule Aesir.ZoneServer.Mmo.Skill.TaekwonRanker do
  @moduledoc """
  The TaeKwon ranker test: a TaeKwon or Baby TaeKwon (not a later class) of
  base level 90 or more who is on the TaeKwon board.

  Board membership alone (`TaekwonBoard.member?/1`) is a separate, weaker test
  some rules use; this one adds the class and level gates.
  """

  alias Aesir.ZoneServer.Mmo.Fame
  alias Aesir.ZoneServer.Mmo.Fame.TaekwonBoard

  @min_base_level 90

  @doc "Whether the character is a TaeKwon ranker, read from the current board."
  @spec eligible?(pos_integer(), non_neg_integer(), pos_integer()) :: boolean()
  def eligible?(character_id, job_id, base_level) do
    Fame.category(job_id) == :taekwon and base_level >= @min_base_level and
      TaekwonBoard.member?(character_id)
  end
end
