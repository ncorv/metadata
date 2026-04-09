defmodule Metadata.Boot.Palette do
  @moduledoc """
  Random ANSI color palette for iPXE boot-screen echo lines.

  iPXE interprets `${0x1b}` as the ESC character at runtime, so all escape
  sequences are expressed as literal `${0x1b}[...m` strings ... no actual ESC
  bytes in the rendered script.

  Palettes are curated `{fg, bg}` pairs using bright foreground codes (bold
  + 90–97 range) over dark background codes (40–47) so every combination
  is readable on a real console.
  """

  # {foreground_attrs, background_code}
  # fg uses "1;9X" (bold + bright color), bg uses "4X" (dark color)
  @palettes [
    {"1;96", "44"},   # bold bright-cyan   on dark-blue
    {"1;93", "44"},   # bold bright-yellow on dark-blue
    {"1;92", "40"},   # bold bright-green  on black
    {"1;97", "41"},   # bold white         on dark-red
    {"1;96", "40"},   # bold bright-cyan   on black
    {"1;93", "45"},   # bold bright-yellow on dark-magenta
    {"1;97", "46"},   # bold white         on dark-cyan
    {"1;92", "44"},   # bold bright-green  on dark-blue
    {"1;97", "42"},   # bold white         on dark-green
    {"1;95", "40"},   # bold bright-magenta on black
    {"1;93", "41"},   # bold bright-yellow on dark-red
    {"1;97", "45"},   # bold white         on dark-magenta
    {"1;93", "40"},   # bold bright-yellow on black
    {"1;96", "45"}    # bold bright-cyan   on dark-magenta
  ]

  @esc "${0x1b}"
  @reset "#{@esc}[0m"

  @type t() :: %{color: String.t(), reset: String.t()}

  @doc """
  Returns a random `%{color: ..., reset: ...}` map.

  `color` is an iPXE escape sequence string that sets the fg + bg.
  `reset` clears all attributes.

  Embed them directly in echo lines:

      "echo \#{palette.color}  hello  \#{palette.reset}"
  """
  @spec random() :: t()
  def random do
    {fg, bg} = Enum.random(@palettes)
    %{color: "#{@esc}[#{bg};#{fg}m", reset: @reset}
  end
end
