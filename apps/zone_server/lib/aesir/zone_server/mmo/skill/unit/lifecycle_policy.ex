defmodule Aesir.ZoneServer.Mmo.Skill.Unit.LifecyclePolicy do
  @moduledoc """
  Bounded actions for a skill-unit group when its caster or target disappears,
  plus an optional exclusive family.

  A caster that leaves the map ends its group (`on_caster_loss`), or the group
  skips its scheduled actions until normal expiry. A caster that dies leaves
  its group acting until it expires (`on_caster_death: :continue`): a dead
  player's field still strikes, a dead monster's deals no damage. A group that
  belongs to a status or a sequence the death ends declares `:expire`. A monster
  no spawn placed leaves the world as it dies, so its groups follow
  `on_caster_loss`.
  """

  use TypedStruct

  @typedoc "A supported loss action for a persistent skill-unit group."
  @type action :: :expire | :skip_action

  @typedoc "What a group does when its caster dies."
  @type death_action :: :continue | :expire

  @typedoc """
  The optional mutually exclusive family this group belongs to.

  A caster holds at most one group per family: placing a new member removes the
  caster's existing one (the Sage element fields). Other casters' groups are
  never touched.

  A `family_companion` group sits outside that family: a member's placement
  never finds it and it donates no duration, but it is cleared together with
  the family, and its own placement always clears the family and the other
  companions.
  """
  @type exclusive_family :: atom() | nil

  @typedoc """
  When placing a family member clears the caster's family.

  `:when_held` clears it only when the caster already holds a member, and the
  new group may inherit that member's remaining duration. `:always` clears it
  unconditionally, even when the placement keeps no cell, and never inherits.
  """
  @type family_clear :: :when_held | :always

  typedstruct do
    field :on_caster_loss, action(), default: :expire
    field :on_caster_death, death_action(), default: :continue
    field :on_target_loss, action(), default: :expire
    field :exclusive_family, exclusive_family(), default: nil
    field :inherit_family_duration, boolean(), default: false
    field :family_clear, family_clear(), default: :when_held
    field :family_companion, exclusive_family(), default: nil
  end
end
