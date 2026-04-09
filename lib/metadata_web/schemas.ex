defmodule MetadataWeb.Schemas do
  alias OpenApiSpex.Schema

  defmodule ErrorResponse do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "ErrorResponse",
      type: :object,
      properties: %{
        error: %Schema{type: :string, description: "Error message"},
        errors: %Schema{type: :object, description: "Field-level validation errors", additionalProperties: true}
      }
    })
  end

  defmodule Instance do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "Instance",
      type: :object,
      properties: %{
        config_mac: %Schema{type: :string, description: "Normalized MAC address"},
        distro: %Schema{type: :string, enum: ["ubuntu", "debian", "fedora", "centos", "rocky", "alma", "arch"]},
        image_url: %Schema{type: :string, format: :uri},
        status: %Schema{type: :string, enum: ["created", "provisioned", "deployed", "error"]},
        provision_stage: %Schema{type: :string, nullable: true, description: "Last stage reported by provisioning script"},
        inserted_at: %Schema{type: :string, format: :"date-time"},
        updated_at: %Schema{type: :string, format: :"date-time"}
      }
    })
  end

  defmodule Config do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "Config",
      type: :object,
      properties: %{
        mac: %Schema{type: :string, description: "Normalized MAC address (primary key)"},
        hostname: %Schema{type: :string, nullable: true},
        fqdn: %Schema{type: :string, nullable: true},
        locale: %Schema{type: :string, nullable: true},
        timezone: %Schema{type: :string, nullable: true},
        manage_etc_hosts: %Schema{type: :boolean, nullable: true},
        manage_resolv_conf: %Schema{type: :boolean, nullable: true},
        ssh_pwauth: %Schema{type: :boolean},
        packages: %Schema{type: :array, items: %Schema{type: :string}},
        runcmd: %Schema{type: :array, items: %Schema{type: :string}},
        bootcmd: %Schema{type: :array, items: %Schema{type: :string}},
        instance: %Schema{nullable: true, anyOf: [Instance, %Schema{type: :object}]},
        inserted_at: %Schema{type: :string, format: :"date-time"},
        updated_at: %Schema{type: :string, format: :"date-time"}
      }
    })
  end

  defmodule ConfigResponse do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "ConfigResponse",
      type: :object,
      properties: %{
        data: Config
      }
    })
  end

  defmodule ConfigListResponse do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "ConfigListResponse",
      type: :object,
      properties: %{
        data: %Schema{type: :array, items: Config}
      }
    })
  end

  defmodule InstanceResponse do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "InstanceResponse",
      type: :object,
      properties: %{
        data: Instance
      }
    })
  end

  defmodule InstanceListResponse do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "InstanceListResponse",
      type: :object,
      properties: %{
        data: %Schema{type: :array, items: Instance}
      }
    })
  end

  defmodule CreateConfigRequest do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "CreateConfigRequest",
      type: :object,
      required: [:config],
      properties: %{
        config: %Schema{
          type: :object,
          required: [:mac],
          properties: %{
            mac: %Schema{type: :string, description: "MAC address (any format)"},
            hostname: %Schema{type: :string},
            fqdn: %Schema{type: :string},
            locale: %Schema{type: :string},
            timezone: %Schema{type: :string},
            packages: %Schema{type: :array, items: %Schema{type: :string}},
            runcmd: %Schema{type: :array, items: %Schema{type: :string}},
            bootcmd: %Schema{type: :array, items: %Schema{type: :string}}
          }
        },
        instance: %Schema{
          type: :object,
          nullable: true,
          properties: %{
            distro: %Schema{type: :string, enum: ["ubuntu", "debian", "fedora", "centos", "rocky", "alma", "arch"]},
            image_url: %Schema{type: :string, format: :uri}
          }
        }
      }
    })
  end

  defmodule UpdateInstanceRequest do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "UpdateInstanceRequest",
      type: :object,
      required: [:instance],
      properties: %{
        instance: %Schema{
          type: :object,
          properties: %{
            distro: %Schema{type: :string, enum: ["ubuntu", "debian", "fedora", "centos", "rocky", "alma", "arch"]},
            image_url: %Schema{type: :string, format: :uri},
            status: %Schema{type: :string, enum: ["created", "provisioned", "deployed", "error"]}
          }
        }
      }
    })
  end

  defmodule BootConfigResponse do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "BootConfigResponse",
      type: :object,
      properties: %{
        distro: %Schema{type: :string},
        image_url: %Schema{type: :string, format: :uri},
        hostname: %Schema{type: :string, nullable: true}
      }
    })
  end

  defmodule StatusResponse do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "StatusResponse",
      type: :object,
      properties: %{
        status: %Schema{type: :string},
        config_mac: %Schema{type: :string}
      }
    })
  end

  defmodule ProgressRequest do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "ProgressRequest",
      type: :object,
      required: [:stage],
      properties: %{
        stage: %Schema{type: :string, description: "Current provisioning script stage"}
      }
    })
  end

  defmodule ProgressResponse do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "ProgressResponse",
      type: :object,
      properties: %{
        provision_stage: %Schema{type: :string},
        config_mac: %Schema{type: :string}
      }
    })
  end
end
