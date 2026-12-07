defmodule Aesir.ZoneServer.Mmo.Combat.SkillHitDisplayTest do
  @moduledoc """
  The skill hit display follows the reference's default display: the skill
  DB `Hit`, a one-division splash recipient shown as a splash, and the level
  shown as is, with a skill's own display replacing either.
  """
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Combat.SkillHitDisplay

  @bash 5
  @fire_ball 17
  @demon_bane 23
  @frost_nova 88
  @sonic_blow 136
  @self_destruction 173

  @primary %{unit_type: :mob, unit_id: 1}
  @other %{unit_type: :mob, unit_id: 2}

  describe "resolve/5" do
    test "a direct hit shows the skill DB Hit at its level" do
      assert SkillHitDisplay.resolve(@bash, @primary, :direct, 1) ==
               [type: :single, level_display: :level]

      assert SkillHitDisplay.resolve(@sonic_blow, @primary, :direct, 8) ==
               [type: :multi_hit, level_display: :level]

      assert SkillHitDisplay.resolve(@demon_bane, @primary, :direct, 1) ==
               [type: :normal, level_display: :level]
    end

    test "an unknown skill shows as a normal hit" do
      assert SkillHitDisplay.resolve(99_999, @primary, :direct, 1) ==
               [type: :normal, level_display: :level]
    end

    test "a one-division splash recipient shows as a splash, its primary does not" do
      delivery = {:splash, {:mob, 1}}

      assert [type: :single, level_display: :level] =
               SkillHitDisplay.resolve(@fire_ball, @primary, delivery, 1)

      assert [type: :splash, level_display: :level] =
               SkillHitDisplay.resolve(@fire_ball, @other, delivery, 1)

      assert [type: :splash, level_display: :level] =
               SkillHitDisplay.resolve(@fire_ball, @primary, {:splash, nil}, 1)
    end

    test "a multi-division splash recipient keeps the skill DB Hit" do
      assert [type: :multi_hit, level_display: :level] =
               SkillHitDisplay.resolve(@sonic_blow, @other, {:splash, {:mob, 1}}, 2)

      assert [type: :splash, level_display: :level] =
               SkillHitDisplay.resolve(@sonic_blow, @other, {:splash, {:mob, 1}}, 1)
    end

    test "an NPC skill's splash and Frost Nova's area recipients are never splash recipients" do
      assert [type: :single, level_display: :level] =
               SkillHitDisplay.resolve(@self_destruction, @other, {:splash, {:mob, 1}}, 1)

      assert [type: :single, level_display: :level] =
               SkillHitDisplay.resolve(@frost_nova, @other, {:area, {:mob, 1}}, 1)

      assert [type: :splash, level_display: :level] =
               SkillHitDisplay.resolve(@fire_ball, @other, {:area, {:mob, 1}}, 1)
    end

    test "a unit hit is never a splash recipient" do
      assert [type: :single, level_display: :level] =
               SkillHitDisplay.resolve(@fire_ball, @other, :unit, 1)
    end

    test "a skill's own display replaces the resolved one" do
      assert [type: :multi_hit, level_display: :unleveled] =
               SkillHitDisplay.resolve(@fire_ball, @other, {:splash, {:mob, 1}}, 1,
                 display_type: :multi_hit,
                 level_display: :unleveled
               )

      assert [type: :splash, level_display: :level] =
               SkillHitDisplay.resolve(@bash, @primary, :direct, 1, splash_recipient: true)

      assert [type: :single, level_display: :level] =
               SkillHitDisplay.resolve(@fire_ball, @other, {:splash, nil}, 1,
                 splash_recipient: false
               )

      assert [type: :splash, level_display: :level, display_skill_id: 253] =
               SkillHitDisplay.resolve(@bash, @primary, :unit, 1,
                 display_type: :splash,
                 display_skill_id: 253
               )
    end

    test "a recipient-dependent level display picks by splash recipient" do
      level = %{splash_recipient: :unleveled, other: :no_animation}
      delivery = {:splash, {:mob, 1}}

      assert [type: :splash, level_display: :no_animation] =
               SkillHitDisplay.resolve(@bash, @primary, delivery, 1,
                 display_type: :splash,
                 level_display: level
               )

      assert [type: :splash, level_display: :unleveled] =
               SkillHitDisplay.resolve(@bash, @other, delivery, 1,
                 display_type: :splash,
                 level_display: level
               )
    end
  end

  test "direct/2 shows the skill DB Hit unless overridden" do
    assert SkillHitDisplay.direct(@sonic_blow) == [type: :multi_hit, level_display: :level]
    assert SkillHitDisplay.direct(99_999) == [type: :normal, level_display: :level]

    assert SkillHitDisplay.direct(@sonic_blow, level_display: :unleveled) ==
             [type: :multi_hit, level_display: :unleveled]
  end
end
