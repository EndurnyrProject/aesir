defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Suiton do
  @moduledoc """
  Hidden Water (SC_SUITON), held while standing in a Hidden Water field.

  `val1` is the field's level and `val2` arrives as 1 when the holder is
  penalized (a versus map, or an enemy of the field). A penalized holder that is
  not of the Ninja line loses `3 * div(level + 1, 3)` AGI (one less above level
  4: 0, 3, 3, 3, 5, 5, 5, 8, 8, 8) and walks at half speed (`val3` 50), and is
  stopped where it stands unless it resists a forced stop. Otherwise the status
  is held with no penalty (`val2` and `val3` 0). Bosses are immune; it survives
  Dispel and death. Identical in renewal and pre-renewal.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_suiton,
    no_dispel: true,
    no_clear_buff: false,
    clear_buff_flags: [:debuff],
    properties: [:debuff],
    calc_flags: [:agi, :speed],
    flags: [:no_clearance, :no_banishing_buster],
    immunity: [:boss],
    bypass_resistance: true,
    no_save: true,
    remove_on_death: false,
    icon: :nj_suiton

  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.StatusEffect.Helpers

  @impl true
  def on_apply(target, instance, context) do
    if instance.val2 in [nil, 0] or ninja_line?(target, context) do
      {:ok, %{instance | val2: 0, val3: 0}}
    else
      level = instance.val1
      agi = 3 * div(level + 1, 3) - if(level > 4, do: 1, else: 0)
      if not Knockback.stop_immune?(target), do: Helpers.force_stop_walking(target)
      {:ok, %{instance | val2: agi, val3: 50}}
    end
  end

  @impl true
  def modifiers(%{val3: slow}, _context) when slow in [nil, 0], do: %{}
  def modifiers(%{val2: agi, val3: slow}, _context), do: %{agi: -agi, movement_speed: slow}

  defp ninja_line?({:player, _id}, context) do
    case get_in(context, [:target, :job_id]) do
      job_id when is_integer(job_id) ->
        Bitwise.band(JobMapid.from_job(job_id), 0xFF) == JobMapid.from_job(:ninja)

      _unknown ->
        false
    end
  end

  defp ninja_line?(_target, _context), do: false
end
