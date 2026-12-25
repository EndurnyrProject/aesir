defmodule Aesir.ZoneServer.Mmo.Skills.Merchant.McChangecartTest do
  use ExUnit.Case, async: true

  import Mimic

  alias Aesir.ZoneServer.Mmo.Skills.Merchant.McChangecart
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Player.Handlers.CartHandler

  setup :set_mimic_from_context
  setup :verify_on_exit!

  defp caster(opts) do
    PlayerStateFixture.build(%{
      character_id: 1000,
      map_name: "prontera",
      x: 10,
      y: 10,
      cart_type: Keyword.get(opts, :cart_type, 1),
      stats: %{
        progression: %{
          base_level: Keyword.get(opts, :base_level, 50),
          learned_skills: Keyword.get(opts, :learned_skills, %{154 => 1})
        }
      }
    })
  end

  describe "begin_attempt/4" do
    test "cannot begin without a mounted cart, without touching the handler" do
      reject(&CartHandler.change_cart_tier/2)

      assert {:error, :cart} =
               McChangecart.begin_attempt(
                 caster(cart_type: 0),
                 :self,
                 1,
                 McChangecart.definition()
               )
    end
  end

  describe "cast/4" do
    test "offers the tiers the base level permits as a nonblocking choice, changing nothing" do
      reject(&CartHandler.change_cart_tier/2)

      assert {:ok, %{cart_type: 1, pending_menu_offer: offer}} =
               McChangecart.cast(caster(base_level: 70), :self, 1, McChangecart.definition())

      assert %{
               skill_id: 154,
               kind: :OPTIONS,
               level: 1,
               entry_ids: [1, 2, 3],
               labels: ["Cart 1", "Cart 2", "Cart 3"],
               context: %{nonblocking: true}
             } = offer
    end
  end

  describe "on_menu_reply/3" do
    test "without Change Cart learned the choice closes silently and changes nothing" do
      reject(&CartHandler.change_cart_tier/2)
      caster = caster(learned_skills: %{})

      assert {:silent, ^caster} = McChangecart.on_menu_reply(caster, %{id: 2, extras: []}, 1)
    end
  end
end
