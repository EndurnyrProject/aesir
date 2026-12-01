defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Bunsinjyutsu do
  @moduledoc """
  Mirror Image (SC_BUNSINJYUTSU), started by its skill with `val1` the skill
  level: `val2` charges, `div(val1 + 1, 2)`, identical in renewal and
  pre-renewal.

  Each weapon hit it evades (`StatusEffect.Cicada`) spends a charge, without a
  push. Not saved at logout; ends on Dispel, buff clears, Hermode and death;
  survives Clearance.

  On a player it hides the view clothes palette while it holds (`dye`).
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_bunsinjyutsu,
    no_save: true,
    dye: true,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    flags: [:no_clearance],
    opt3: :bunsin,
    icon: :nj_bunsinjyutsu

  @impl true
  def on_apply(_target, %{val1: level} = instance, _context),
    do: {:ok, %{instance | val2: div(level + 1, 2)}}
end
