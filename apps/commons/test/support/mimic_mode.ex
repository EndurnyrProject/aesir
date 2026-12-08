defmodule Aesir.MimicMode do
  @moduledoc """
  Legacy global-mode setup, `setup {Aesir.MimicMode, :global}`. Do not add new uses.

  It was written when Mimic handed global mode back only on the owner's `:DOWN`,
  which leaked the mode into the next test. Mimic 2.5 releases global mode in an
  `on_exit` callback of its own, so a test file claims its mode with
  `setup :set_mimic_from_context` (private when the module is async, global when it
  is sync). The remaining callers are allowlisted by the zone server's Mimic
  conventions test, and that list only shrinks.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc """
  Runs the test in Mimic's global mode and restores private mode afterwards.
  """
  @spec global(map()) :: :ok
  def global(_context \\ %{}) do
    :ok = Mimic.set_mimic_global()
    on_exit(&Mimic.set_mimic_private/0)
    :ok
  end
end
