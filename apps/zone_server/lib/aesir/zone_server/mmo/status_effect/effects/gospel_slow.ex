defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.GospelSlow do
  @moduledoc """
  Battle Chant slow (SC_GOSPEL, enemy side).

  One of Gospel's ten afflictions: for 20 seconds the victim moves 75 percent
  slower and attacks slower. The attack-speed penalty rides the rate channel in
  both modes with different magnitudes: 25 in pre-renewal, 75 in renewal. A
  chanting caster never receives it (`prevented_by: [:sc_gospel]`).

  The reference keys every side of Gospel off one status id with a
  discriminator; Aesir's static status properties force the enemy half onto its
  own id, which shares the Gospel icon and meets the other sides through
  `Gospel.overlap/3`. A script starts it with the reference's enemy side in
  `val4`.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_gospel_slow,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    no_save: true,
    properties: [:debuff],
    prevented_by: [:sc_gospel],
    calc_flags: [:speed, :aspd],
    icon: :gospel,
    reference_status: :sc_gospel

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.AspdPenalty
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Gospel

  @impl true
  defdelegate overlap(target, held, incoming), to: Gospel

  @impl true
  def script_variant(_holder_id, params),
    do: if(Gospel.script_side(params) == :enemy, do: {:ok, params}, else: :other)

  @impl true
  def modifiers(_instance, context) do
    percent = if GameMode.mode() == :renewal, do: 75, else: 25
    Map.put(AspdPenalty.modifiers(percent, context), :movement_speed, 75)
  end
end
