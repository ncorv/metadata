defmodule Metadata.CloudInit.Sections.System do
  @moduledoc "System identity section: hostname, fqdn, timezone, locale, flags, password, final_message."

  defstruct [:hostname, :fqdn, :timezone, :locale,
             :manage_etc_hosts, :manage_resolv_conf,
             :password, :final_message, :ssh_pwauth]

  def from_config(config) do
    %__MODULE__{
      hostname: config.hostname,
      fqdn: config.fqdn,
      timezone: config.timezone,
      locale: config.locale,
      manage_etc_hosts: config.manage_etc_hosts,
      manage_resolv_conf: config.manage_resolv_conf,
      password: config.password,
      final_message: config.final_message,
      ssh_pwauth: config.ssh_pwauth
    }
  end

  defimpl Metadata.CloudInit.Section do
    def to_yaml(s) do
      lines =
        [
          field("hostname", s.hostname),
          field("fqdn", s.fqdn),
          field("timezone", s.timezone),
          field("locale", s.locale),
          if(s.manage_etc_hosts == true, do: "manage_etc_hosts: true"),
          if(s.manage_resolv_conf == true, do: "manage_resolv_conf: true"),
          pass("password", s.password),
          ssh_pwauth(s.ssh_pwauth),
          quoted("final_message", s.final_message)
        ]
        |> Enum.reject(&is_nil/1)

      if lines == [], do: nil, else: Enum.join(lines, "\n")
    end

    defp field(key, val) when is_binary(val) and val != "", do: "#{key}: #{val}"
    defp field(_, _), do: nil

    defp pass(key, val) when is_binary(val) and val != "", do: "#{key}: '#{val}'"
    defp pass(_, _), do: nil

    defp quoted(key, val) when is_binary(val) and val != "", do: "#{key}: '#{val}'"
    defp quoted(_, _), do: nil

    defp ssh_pwauth(true), do: "ssh_pwauth: true"
    defp ssh_pwauth(false), do: "ssh_pwauth: false"
    defp ssh_pwauth(_), do: nil
  end
end
