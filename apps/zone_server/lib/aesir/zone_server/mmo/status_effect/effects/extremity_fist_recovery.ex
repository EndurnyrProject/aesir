defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.ExtremityFistRecovery do
  @moduledoc """
  Asura recovery (SC_EXTREMITYFIST).

  The self-inflicted aftermath of an Asura Strike. It is non-persistent and
  cannot be dispelled, and while it lasts a Monk-classed player's natural SP
  regeneration stops, so the drained pool cannot immediately refill (skill SP
  regeneration continues). Other holders and players with the Monk link keep
  their regeneration. The equivalent freeze on
  the caster's actions is the skill's after-cast delay, committed by the skill
  interpreter, not this status.

  Renewal halts SP regeneration for 3 s after the strike; pre-renewal for 5 minutes.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_extremityfist,
    no_dispel: true,
    no_clear_buff: false,
    clear_buff_flags: [:debuff],
    no_save: true,
    bypass_resistance: true,
    properties: [:debuff],
    calc_flags: [:regen],
    flags: [:recalc_now_on_start],
    duration: 3_000,
    icon: :extremityfist

  alias Aesir.ZoneServer.Mmo.JobManagement.JobLineage
  alias Aesir.ZoneServer.Mmo.SoulLink

  @impl true
  def modifiers(_instance, context) do
    if JobLineage.monk_classed?(get_in(context, [:target, :job_id])) and
         not SoulLink.held?({context[:unit_type], context[:target_id]}, :monk),
       do: %{no_natural_sp_regen: true},
       else: %{}
  end
end
