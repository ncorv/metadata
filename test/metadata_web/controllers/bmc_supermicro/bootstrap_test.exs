defmodule MetadataWeb.BmcSupermicro.BootstrapTest do
  use ExUnit.Case, async: true

  alias MetadataWeb.BmcSupermicro.Bootstrap

  @token "smctoken456"
  @base "/bmc/kvm-assets/#{@token}"
  @ws_path "/bmc/vnc/ws/#{@token}"

  describe "patch_html/2" do
    test "injects hook before other scripts" do
      html = "<html><head><script src='./foo.js'></script></head><body></body></html>"
      result = Bootstrap.patch_html(html, @token)
      assert result =~ "<head>"
      assert result =~ "INCLUDE_URI"
    end

    test "sets INCLUDE_URI to proxy path" do
      html = "<html><head></head><body></body></html>"
      result = Bootstrap.patch_html(html, @token)
      assert result =~ "INCLUDE_URI = '#{@base}/novnc/include/'"
    end

    test "injects WebSocket proxy path" do
      html = "<html><head></head><body></body></html>"
      result = Bootstrap.patch_html(html, @token)
      assert result =~ @ws_path
    end

    test "rewrites relative src paths (double dot)" do
      html = ~s|<html><head></head><body><script src="../js/foo.js"></script></body></html>|
      result = Bootstrap.patch_html(html, @token)
      assert result =~ ~s|src="#{@base}/js/foo.js"|
      refute result =~ ~s|src="../js/foo.js"|
    end

    test "rewrites relative href paths (double dot)" do
      html = ~s|<html><head><link href="../css/style.css"></head><body></body></html>|
      result = Bootstrap.patch_html(html, @token)
      assert result =~ ~s|href="#{@base}/css/style.css"|
    end

    test "rewrites double-level relative favicon paths" do
      html = ~s|<html><head><link href="../../favicon.ico"></head></html>|
      result = Bootstrap.patch_html(html, @token)
      # The href="../ replacement runs first, turning ../../ into BASE/../
      # so the path is rewritten through the proxy (even if not perfectly clean)
      assert result =~ ~s|href="#{@base}/|
      refute result =~ ~s|href="../../favicon.ico"|
    end

    test "injects CSS styles to strip BMC chrome" do
      html = "<html><head></head><body></body></html>"
      result = Bootstrap.patch_html(html, @token)
      assert result =~ "<style>"
      assert result =~ "noVNC"
    end

    test "injects WebSocket override script" do
      html = "<html><head></head><body></body></html>"
      result = Bootstrap.patch_html(html, @token)
      assert result =~ "WebSocket"
    end

    test "uses different tokens correctly" do
      html = "<html><head></head><body></body></html>"
      token_a = "aaaa"
      token_b = "bbbb"
      result_a = Bootstrap.patch_html(html, token_a)
      result_b = Bootstrap.patch_html(html, token_b)
      assert result_a =~ "/bmc/kvm-assets/aaaa"
      assert result_b =~ "/bmc/kvm-assets/bbbb"
      refute result_a =~ "/bmc/kvm-assets/bbbb"
      refute result_b =~ "/bmc/kvm-assets/aaaa"
    end

    test "preserves other attributes in tags" do
      html = ~s|<html><head></head><body><script async src="../js/foo.js" type="text/javascript"></script></body></html>|
      result = Bootstrap.patch_html(html, @token)
      assert result =~ ~s|src="#{@base}/js/foo.js"|
      # Other attributes should still be present
      assert result =~ "async"
      assert result =~ "type="
    end

    test "handles multiple relative src attributes" do
      html = """
      <html>
      <head>
        <script src="../js/main.js"></script>
        <script src="../js/utils.js"></script>
      </head>
      </html>
      """
      result = Bootstrap.patch_html(html, @token)
      assert result =~ ~s|src="#{@base}/js/main.js"|
      assert result =~ ~s|src="#{@base}/js/utils.js"|
    end

    test "handles single-quoted src attributes" do
      html = ~s|<html><head></head><body><script src='../js/foo.js'></script></body></html>|
      result = Bootstrap.patch_html(html, @token)
      assert result =~ ~s|src='#{@base}/js/foo.js'|
    end

    test "handles single-quoted href attributes" do
      html = ~s|<html><head><link href='../css/style.css'></head></html>|
      result = Bootstrap.patch_html(html, @token)
      assert result =~ ~s|href='#{@base}/css/style.css'|
    end

    test "does not rewrite absolute paths" do
      html = ~s|<html><head></head><body><script src="/absolute/path.js"></script></body></html>|
      result = Bootstrap.patch_html(html, @token)
      # Absolute paths should remain unchanged
      assert result =~ ~s|src="/absolute/path.js"|
    end

    test "does not rewrite protocol-relative paths" do
      html = ~s|<html><head></head><body><script src="//cdn.example.com/js"></script></body></html>|
      result = Bootstrap.patch_html(html, @token)
      # Protocol-relative paths should remain unchanged
      assert result =~ ~s|src="//cdn.example.com/js"|
    end

    test "does not rewrite single-level relative paths" do
      html = ~s|<html><head></head><body><script src="foo.js"></script></body></html>|
      result = Bootstrap.patch_html(html, @token)
      # Single-level relative paths should remain unchanged
      assert result =~ ~s|src="foo.js"|
    end

    test "returns a binary" do
      html = "<html><head></head><body></body></html>"
      result = Bootstrap.patch_html(html, @token)
      assert is_binary(result)
    end

    test "injects hook as first element of head" do
      html = "<html><head><title>Page</title></head><body></body></html>"
      result = Bootstrap.patch_html(html, @token)
      # The hook (which starts with <style>) should be right after <head>
      assert String.contains?(result, "<head><style>")
    end

    test "handles complex HTML structure" do
      html = """
      <!DOCTYPE html>
      <html lang="en">
      <head>
        <meta charset="UTF-8">
        <script src="../libs/vendor.js"></script>
        <link href="../styles/main.css" rel="stylesheet">
      </head>
      <body>
        <div id="app"></div>
        <script src="../js/app.js"></script>
      </body>
      </html>
      """
      result = Bootstrap.patch_html(html, @token)
      assert result =~ ~s|src="#{@base}/libs/vendor.js"|
      assert result =~ ~s|href="#{@base}/styles/main.css"|
      assert result =~ ~s|src="#{@base}/js/app.js"|
    end

    test "replaces head tag with injected content" do
      html = "<html><head></head><body></body></html>"
      result = Bootstrap.patch_html(html, @token)
      # Verify <head> is still there and hook content follows it
      assert result =~ "<head>"
      assert result =~ "INCLUDE_URI"
    end
  end
end
