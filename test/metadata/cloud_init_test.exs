defmodule Metadata.CloudInitTest do
  use MetadataWeb.ConnCase, async: true

  alias Metadata.Configs
  alias Metadata.CloudInit

  @mac "aabbccddeeff"
  @metadata_url "http://10.0.0.1:4000"

  defp create_config!(attrs \\ %{}) do
    base = %{
      "mac" => @mac,
      "hostname" => "testhost",
      "timezone" => "America/New_York",
      "locale" => "en_US.UTF-8"
    }

    {:ok, config} = Configs.create_config(Map.merge(base, attrs))
    config
  end

  describe "render/3" do
    test "starts with #cloud-config" do
      config = create_config!()
      output = CloudInit.render(config, @mac, @metadata_url)
      assert String.starts_with?(output, "#cloud-config\n")
    end

    test "renders hostname, fqdn, timezone, locale" do
      config = create_config!(%{"fqdn" => "testhost.example.com"})
      output = CloudInit.render(config, @mac, @metadata_url)

      assert output =~ "hostname: testhost"
      assert output =~ "fqdn: testhost.example.com"
      assert output =~ "timezone: America/New_York"
      assert output =~ "locale: en_US.UTF-8"
    end

    test "omits nil/empty fields" do
      config = create_config!(%{"hostname" => nil, "fqdn" => nil})
      output = CloudInit.render(config, @mac, @metadata_url)

      refute output =~ "hostname:"
      refute output =~ "fqdn:"
    end

    test "renders users with all fields" do
      config =
        create_config!(%{
          "users" => [
            %{
              "name" => "ubuntu",
              "plain_text_passwd" => "ubuntu",
              "lock_passwd" => false,
              "shell" => "/bin/bash",
              "groups" => ["sudo", "docker"],
              "sudo" => "ALL=(ALL) NOPASSWD:ALL",
              "ssh_authorized_keys" => ["ssh-rsa AAAA..."]
            }
          ]
        })

      output = CloudInit.render(config, @mac, @metadata_url)

      assert output =~ "users:"
      assert output =~ "  - name: ubuntu"
      assert output =~ "    plain_text_passwd: 'ubuntu'"
      assert output =~ "    lock_passwd: false"
      assert output =~ "    shell: /bin/bash"
      assert output =~ "    groups: sudo, docker"
      assert output =~ "    sudo: 'ALL=(ALL) NOPASSWD:ALL'"
      assert output =~ "    ssh_authorized_keys:"
      assert output =~ "      - ssh-rsa AAAA..."
    end

    test "renders groups" do
      config =
        create_config!(%{
          "groups" => [
            %{"name" => "admin", "members" => ["alice", "bob"]},
            %{"name" => "docker"}
          ]
        })

      output = CloudInit.render(config, @mac, @metadata_url)
      assert output =~ "groups:"
      assert output =~ "  - admin: [alice, bob]"
      assert output =~ "  - docker"
    end

    test "renders ssh_pwauth" do
      config = create_config!(%{"ssh_pwauth" => true})
      output = CloudInit.render(config, @mac, @metadata_url)
      assert output =~ "ssh_pwauth: true"
    end

    test "renders packages and package flags" do
      config =
        create_config!(%{
          "packages" => ["curl", "vim"],
          "package_update" => true,
          "package_upgrade" => true
        })

      output = CloudInit.render(config, @mac, @metadata_url)
      assert output =~ "packages:"
      assert output =~ "  - curl"
      assert output =~ "  - vim"
      assert output =~ "package_update: true"
      assert output =~ "package_upgrade: true"
    end

    test "renders write_files" do
      config =
        create_config!(%{
          "write_files" => [
            %{"path" => "/etc/motd", "content" => "hello"}
          ]
        })

      output = CloudInit.render(config, @mac, @metadata_url)
      assert output =~ "write_files:"
      assert output =~ "  - path: /etc/motd"
      assert output =~ "    content: |"
    end

    test "renders runcmd and bootcmd" do
      config =
        create_config!(%{
          "runcmd" => ["echo hello"],
          "bootcmd" => ["echo boot"]
        })

      output = CloudInit.render(config, @mac, @metadata_url)
      assert output =~ "runcmd:"
      assert output =~ "  - echo hello"
      assert output =~ "bootcmd:"
      assert output =~ "  - echo boot"
    end

    test "renders chpasswd" do
      config =
        create_config!(%{
          "chpasswd" => %{
            "expire" => false,
            "users" => [%{"name" => "root", "password" => "secret", "type" => "text"}]
          }
        })

      output = CloudInit.render(config, @mac, @metadata_url)
      assert output =~ "chpasswd:"
      assert output =~ "  expire: false"
      assert output =~ "    - name: root"
      assert output =~ "      password: 'secret'"
    end

    test "renders phone_home only when explicitly configured" do
      config = create_config!()
      output = CloudInit.render(config, @mac, @metadata_url)
      refute output =~ "phone_home:"
      refute output =~ "/boot/provisioned"
    end

    test "renders phone_home when configured" do
      config =
        create_config!(%{
          "phone_home" => %{"url" => "http://example.com/callback", "post" => "all", "tries" => 5}
        })

      output = CloudInit.render(config, @mac, @metadata_url)
      assert output =~ "phone_home:"
      assert output =~ "  url: http://example.com/callback"
      assert output =~ "  tries: 5"
    end

    test "renders growpart" do
      config = create_config!(%{"growpart" => %{"mode" => "auto"}})
      output = CloudInit.render(config, @mac, @metadata_url)
      assert output =~ "growpart:"
      assert output =~ "  mode: auto"
    end

    test "renders ntp" do
      config =
        create_config!(%{
          "ntp" => %{"enabled" => true, "servers" => ["0.pool.ntp.org"]}
        })

      output = CloudInit.render(config, @mac, @metadata_url)
      assert output =~ "ntp:"
      assert output =~ "  servers:"
      assert output =~ "    - 0.pool.ntp.org"
    end

    test "renders final_message" do
      config = create_config!(%{"final_message" => "all done"})
      output = CloudInit.render(config, @mac, @metadata_url)
      assert output =~ "final_message: 'all done'"
    end

    test "output ends with newline" do
      config = create_config!()
      output = CloudInit.render(config, @mac, @metadata_url)
      assert String.ends_with?(output, "\n")
    end
  end
end
