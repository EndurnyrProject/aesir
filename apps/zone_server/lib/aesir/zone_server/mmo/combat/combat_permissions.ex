defmodule Aesir.ZoneServer.Mmo.Combat.CombatPermissions do
  @moduledoc """
  Whether a source may act on a target: account-group combat bans of the
  source's master, and attack immunity of the target's master.
  """

  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess

  @typedoc "A registered combat flag: a group ban, or attack immunity."
  @type flag :: PortalAccess.combat_ban() | :immune
end
