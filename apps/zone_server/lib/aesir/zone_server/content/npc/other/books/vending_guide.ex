defmodule Aesir.ZoneServer.Content.Npc.Other.Books.VendingGuide do
  @moduledoc """
  A beginner’s guide to vending.

  ## Behavior

  - Readers can learn the prerequisites for vending and how to set up a shop.

  ## Credits

  - Original from rAthena, authors and contributors
    - L0ne_W0lf
    - Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/books.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prt_in",
        x: 162,
        y: 68,
        dir: 4,
        sprite: 111,
        name: "Vending Guide",
        scope: :shared,
        unique_name: "Vending Guide#pront"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("^FF0000[Vending Guide for Dummies]^000000")
      |> mes("So you want to open your own shop")
      |> mes("so that you can sell items to other")
      |> mes("players and make zeny?")
      |> next()
      |> select(["Yes, I do!", "Close the book."])

    if choice == 1, do: read_guide(ctx), else: close(ctx)
  end

  defp read_guide(ctx) do
    ctx
    |> mes("^FF0000[Vending Guide for Dummies]^000000")
    |> mes("First, only certain job classes can")
    |> mes("open vending shops. As a Merchant,")
    |> mes("Blacksmith or Alchemist, you must")
    |> mes("first learn ^009933Level 5 Enlarge Weight^000000")
    |> mes("^009933Limit^000000, and then learn the ^009933Pushcart^000000")
    |> mes("skill.")
    |> next()
    |> mes("^FF0000[Vending Guide for Dummies]^000000")
    |> mes("When you have learned the Pushcart")
    |> mes("skill, you can go ahead and rent a")
    |> mes("Cart form a Kafra Employee. Once")
    |> mes("this cart is equipped, it won't")
    |> mes("disappear as long as you don't take")
    |> mes("it off.")
    |> next()
    |> mes("^FF0000[Vending Guide for Dummies]^000000")
    |> mes("However, equipping a Cart reduces")
    |> mes("your movement speed. You can")
    |> mes("recover this movement speed by")
    |> mes("continuing to add skill points to")
    |> mes("the ^009933Pushcart^000000 skill.")
    |> next()
    |> mes("^FF0000[Vending Guide for Dummies]^000000")
    |> mes("Now, this next part is very")
    |> mes("important. If you want to be able")
    |> mes("to sell what is inside your cart,")
    |> mes("you must learn ^009933Level 3 Pushcart^000000 so")
    |> mes("that youc an learn ^009933Vending^000000,")
    |> mes("allowing you to sell items inside")
    |> mes("your cart.")
    |> next()
    |> mes("^FF0000[Vending Guide for Dummies]^000000")
    |> mes("Remember, only items inside your")
    |> mes("Cart can be sold with the Vending")
    |> mes("skill. Press the '^009933Alt^000000' and ^009933W^000000' keys")
    |> mes("to open the Cart Window labeled")
    |> mes("'Rent a Cart Item.'")
    |> next()
    |> mes("^FF0000[Vending Guide for Dummies]^000000")
    |> mes("You can drag and drop items from")
    |> mes("your Inventory Window into this")
    |> mes("Cart Window. You can also click the")
    |> mes("'^009933items^000000' button int he Equipment")
    |> mes("Window (^009933Alt^000000 + ^009933Q^000000) to open the Cart")
    |> mes("Window.")
    |> next()
    |> mes("^FF0000[Vending Guide for Dummies]^000000")
    |> mes("Now use the Vending skill. Two")
    |> mes("windows will pop up. ^009933Available^000000")
    |> mes("^009933 items for Vending^000000 and ^009933 Vend a Shop^000000.")
    |> next()
    |> mes("^FF0000[Vending Guide for Dummies]^000000")
    |> mes("Drag and drop items from the")
    |> mes("^009933Available items for Vending^000000")
    |> mes("Window into the ^009933Vend a Shop^000000 Window.")
    |> mes("Then, in the ^009933Vend a Shop^000000 window,")
    |> mes("you may set prices and name your")
    |> mes("shop.")
    |> next()
    |> mes("^FF0000[Vending Guide for Dummies]^000000")
    |> mes("After confirming the items and")
    |> mes("prices, click the 'OK' button. The")
    |> mes("^009933My Shop^000000 window will appear.")
    |> mes("Congratulations, you are now")
    |> mes("vending your items!")
    |> next()
    |> mes("^FF0000[Vending Guide for Dummies]^000000")
    |> mes("When you close the ^009933My Shop^000000 window,")
    |> mes("your shop will be closed. You can")
    |> mes("check the prices of your items in")
    |> mes("the ^009933My Shop^000000 window, and your sales")
    |> mes("will be recorded in the chat")
    |> mes("window.")
    |> next()
    |> mes("^FF0000[Vending Guide for Dummies]^000000")
    |> mes("When everything's sold out, the")
    |> mes("shop will automatically close.")
    |> next()
    |> mes("^FF0000[Vending Guide for Dummies]^000000")
    |> mes("SuperNovices can learn all the")
    |> mes("skills needed to open vending")
    |> mes("shops, but none of the Kafra")
    |> mes("Employees will rent Carts to them.")
    |> mes("If only they could find somewhere")
    |> mes("to rent a cart...")
    |> close()
  end
end
