defmodule Aesir.ZoneServer.Mmo.Skills.Merchant.McPushcart do
  @moduledoc """
  Pushcart (MC_PUSHCART, id 39). Learned-only Merchant passive.

  Carries no combat or stat bonus; it exists solely to be learnable in the
  Merchant tree. Its learned level parameterizes the `SC_PUSHCART` walk-speed
  modifier and gates the cart mount flow, which reads the level rather than any
  passive channel here.

  Renewal and pre-renewal agree: a mounted cart slows walking by 50% minus 5% per level (no penalty at level 10), and the cart look tier follows the level.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 39,
    name: :mc_pushcart,
    hit: :normal,
    display_name: "Pushcart",
    max_level: 10,
    target_type: :passive,
    damage_kind: :none,
    damage_type: :damage

  alias Aesir.ZoneServer.Mmo.Skill.Passive

  @behaviour Passive
end
