defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.Warmth do
  @moduledoc """
  One target's Warmth pass. Each attempt waits for the previous one to settle.
  A skip consumes time but no SP. Movement or death ends just this target's pass.
  """
  @pass_ms 100
  @interval_ms 20
  @fee 2

  @type target :: :player | :monster | :boss
  @type draw :: (pos_integer() -> pos_integer())
  @type attempt :: %{
          target: target(),
          sp: non_neg_integer(),
          offset: non_neg_integer(),
          draw: draw()
        }
  @type outcome :: :skipped | :drained | :struck | :moved | :dead | :gone

  @doc "Starts a pass with the caster's available SP."
  @spec start(target(), non_neg_integer(), draw()) :: attempt()
  def start(target, sp, draw \\ &:rand.uniform/1),
    do: %{target: target, sp: sp, offset: 0, draw: draw}

  @doc "Decides only the current attempt, returning the strike's time offset."
  @spec next(attempt()) :: :done | :skip | :drain | :expire | {:strike, non_neg_integer()}
  def next(%{offset: offset}) when offset >= @pass_ms, do: :done
  def next(%{target: :player}), do: :drain

  def next(attempt) do
    cond do
      attempt.target == :boss and attempt.draw.(5) <= 4 -> :skip
      attempt.sp < @fee -> :expire
      true -> {:strike, attempt.offset}
    end
  end

  @doc "Advances past a settled attempt."
  @spec advance(attempt(), outcome()) :: attempt()
  def advance(attempt, outcome) when outcome in [:moved, :dead, :gone],
    do: %{attempt | offset: @pass_ms}

  def advance(attempt, outcome) do
    fee = if outcome == :struck, do: @fee, else: 0
    %{attempt | offset: attempt.offset + @interval_ms, sp: attempt.sp - fee}
  end

  @doc "SP lost by an enemy player per attempt."
  @spec drain_amount() :: pos_integer()
  def drain_amount, do: 10

  @doc "A monster strike adds zero to three cells to the two-cell push."
  @spec push_distance(draw()) :: 2..5
  def push_distance(draw \\ &:rand.uniform/1), do: 1 + draw.(4)
end
