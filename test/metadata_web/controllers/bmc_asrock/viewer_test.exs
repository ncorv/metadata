defmodule MetadataWeb.BmcAsrock.ViewerTest do
  use ExUnit.Case, async: true

  alias MetadataWeb.BmcAsrock.Viewer

  @token "testtoken123"
  @base "/bmc/kvm-assets/#{@token}"
  @ws_path "/bmc/vnc/ws/#{@token}"
  @api_base "/bmc/kvm-api/#{@token}"

  describe "patch_html/3" do
    test "injects hook script after <head> tag" do
      html = "<html><head></head><body></body></html>"
      result = Viewer.patch_html(html, @token, %{})
      assert result =~ "<head>"
      assert result =~ "<script>"
    end

    test "injects WebSocket proxy path" do
      html = "<html><head></head><body></body></html>"
      result = Viewer.patch_html(html, @token, %{})
      assert result =~ @ws_path
    end

    test "injects API proxy base path" do
      html = "<html><head></head><body></body></html>"
      result = Viewer.patch_html(html, @token, %{})
      assert result =~ @api_base
    end

    test "injects asset proxy base path" do
      html = "<html><head></head><body></body></html>"
      result = Viewer.patch_html(html, @token, %{})
      assert result =~ @base
    end

    test "rewrites absolute src paths" do
      html = ~s|<html><head></head><body><script src="/viewer.min.js"></script></body></html>|
      result = Viewer.patch_html(html, @token, %{})
      assert result =~ ~s|src="#{@base}/viewer.min.js"|
      refute result =~ ~s|src="/viewer.min.js"|
    end

    test "rewrites absolute href paths" do
      html = ~s|<html><head><link href="/viewer.min.css"></head><body></body></html>|
      result = Viewer.patch_html(html, @token, %{})
      assert result =~ ~s|href="#{@base}/viewer.min.css"|
      refute result =~ ~s|href="/viewer.min.css"|
    end

    test "rewrites data-main paths" do
      html = ~s|<html><head></head><body><script data-main="/app/main"></script></body></html>|
      result = Viewer.patch_html(html, @token, %{})
      assert result =~ ~s|data-main="#{@base}/app/main"|
    end

    test "does not rewrite protocol-relative URLs" do
      html = ~s|<html><head></head><body><script src="//cdn.example.com/js"></script></body></html>|
      result = Viewer.patch_html(html, @token, %{})
      assert result =~ ~s|src="//cdn.example.com/js"|
    end

    test "injects default privilege 4 when not provided" do
      html = "<html><head></head><body></body></html>"
      result = Viewer.patch_html(html, @token, %{})
      assert result =~ "privilege_id: 4"
    end

    test "uses session privilege when provided" do
      html = "<html><head></head><body></body></html>"
      result = Viewer.patch_html(html, @token, %{privilege: 2})
      assert result =~ "privilege_id: 2"
    end

    test "injects pre-fetched session info when available" do
      session = %{
        kvm_session_info: %{"token" => "kvm-tok-abc", "client_ip" => "10.0.0.1"},
        host: "192.168.1.100"
      }
      html = "<html><head></head><body></body></html>"
      result = Viewer.patch_html(html, @token, session)
      assert result =~ "__bmcKvmSessionInfo"
      assert result =~ "kvm-tok-abc"
      assert result =~ "192.168.1.100"
    end

    test "injects null session info when kvm_session_info not present" do
      html = "<html><head></head><body></body></html>"
      result = Viewer.patch_html(html, @token, %{host: "192.168.1.100"})
      assert result =~ "__bmcKvmSessionInfo = null"
    end

    test "handles <head> tag with attributes (case-insensitive)" do
      html = ~s|<html><HEAD lang="en"></HEAD><body></body></html>|
      result = Viewer.patch_html(html, @token, %{})
      # Should inject after the <HEAD ...> tag
      assert result =~ "<script>"
    end

    test "is a no-op when no <head> tag present" do
      html = "<html><body>no head tag</body></html>"
      result = Viewer.patch_html(html, @token, %{})
      # Should not crash, but won't inject
      assert is_binary(result)
    end

    test "adds kvm_service_status=1 to session info when not present" do
      session = %{
        kvm_session_info: %{"token" => "tok"},
        host: "192.168.1.100"
      }
      html = "<html><head></head><body></body></html>"
      result = Viewer.patch_html(html, @token, session)
      assert result =~ "kvm_service_status"
    end

    test "preserves existing kvm_service_status in session info" do
      session = %{
        kvm_session_info: %{"token" => "tok", "kvm_service_status" => 0},
        host: "192.168.1.100"
      }
      html = "<html><head></head><body></body></html>"
      result = Viewer.patch_html(html, @token, session)
      # Map.put_new means existing value 0 should be preserved
      assert result =~ ~s|"kvm_service_status":0|
    end

    test "injects server_ip from host when session info present" do
      session = %{
        kvm_session_info: %{"token" => "tok"},
        host: "192.168.1.100"
      }
      html = "<html><head></head><body></body></html>"
      result = Viewer.patch_html(html, @token, session)
      assert result =~ ~s|"server_ip":"192.168.1.100"|
    end

    test "handles multiple script tags with different src attributes" do
      html = """
      <html>
      <head></head>
      <body>
        <script src="/app/main.js"></script>
        <script src="/libs/foo.js"></script>
        <link href="/styles/theme.css">
      </body>
      </html>
      """
      result = Viewer.patch_html(html, @token, %{})
      assert result =~ ~s|src="#{@base}/app/main.js"|
      assert result =~ ~s|src="#{@base}/libs/foo.js"|
      assert result =~ ~s|href="#{@base}/styles/theme.css"|
    end

    test "preserves relative paths in src/href" do
      html = ~s|<html><head></head><body><script src="./relative.js"></script></body></html>|
      result = Viewer.patch_html(html, @token, %{})
      assert result =~ ~s|src="./relative.js"|
    end

    test "injects session info with multiple fields" do
      session = %{
        kvm_session_info: %{
          "token" => "abc123",
          "client_ip" => "10.0.0.5",
          "foo" => "bar"
        },
        host: "192.168.1.50"
      }
      html = "<html><head></head><body></body></html>"
      result = Viewer.patch_html(html, @token, session)
      assert result =~ "abc123"
      assert result =~ "10.0.0.5"
      assert result =~ "foo"
      assert result =~ "bar"
    end
  end
end
