defprotocol Metadata.CloudInit.Section do
  @moduledoc """
  Protocol for polymorphic cloud-init section rendering.

  Each cloud-init section type (users, packages, write_files, ntp, etc.)
  implements this protocol to render itself as a YAML fragment. The main
  `CloudInit.render/3` collects sections and joins the non-nil fragments.

  ## Implementations

  Each implementation wraps the data for one cloud-init section and knows
  how to produce its own YAML output. Returns `nil` when the section has
  no data to render.
  """

  @doc "Renders this section as a YAML string fragment, or nil if empty."
  @spec to_yaml(t()) :: String.t() | nil
  def to_yaml(section)
end
