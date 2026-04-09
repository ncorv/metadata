defmodule Metadata.TFTP.SessionTest do
  use ExUnit.Case, async: true

  alias Metadata.TFTP.Session

  defp open_test_socket do
    {:ok, sock} = :gen_udp.open(0, [:binary, active: false])
    {:ok, port} = :inet.port(sock)
    {sock, port}
  end

  defp start_session(content, opts \\ []) do
    {sock, port}  = open_test_socket()
    options       = Keyword.get(opts, :options, %{})

    args = %{
      client_ip:   {127, 0, 0, 1},
      client_port: port,
      filename:    "test.bin",
      content:     content,
      options:     options
    }

    pid = start_supervised!({Session, args})
    {sock, pid}
  end

  defp recv(sock), do: recv(sock, 500)
  defp recv(sock, timeout) do
    case :gen_udp.recv(sock, 0, timeout) do
      {:ok, {_ip, _port, data}} -> data
      {:error, reason}          -> flunk("recv timed out or failed: #{inspect(reason)}")
    end
  end

  defp send_ack(sock, session_port, n) do
    :gen_udp.send(sock, {127, 0, 0, 1}, session_port, <<4::16, n::16>>)
  end

  defp session_port_from(sock) do
    case :gen_udp.recv(sock, 0, 500) do
      {:ok, {_ip, port, data}} -> {port, data}
      {:error, reason}         -> flunk("recv timed out: #{inspect(reason)}")
    end
  end

  defp parse_data(<<3::16, block::16, data::binary>>), do: {block, data}
  defp parse_data(other), do: flunk("expected DATA packet, got #{inspect(other)}")

  defp parse_oack(<<6::16, body::binary>>) do
    body
    |> String.split(<<0>>, trim: true)
    |> Enum.chunk_every(2)
    |> Map.new(fn [k, v] -> {k, v} end)
  end
  defp parse_oack(other), do: flunk("expected OACK packet, got #{inspect(other)}")

  describe "chunk_file/2" do
    test "empty file produces a single empty block" do
      assert Session.chunk_file(<<>>, 512) == [<<>>]
    end

    test "file shorter than block_size produces one short block" do
      content = :binary.copy(<<0xAB>>, 100)
      chunks  = Session.chunk_file(content, 512)
      assert chunks == [content]
      assert length(chunks) == 1
    end

    test "file exactly equal to block_size produces two blocks: data + empty terminator" do
      content = :binary.copy(<<0xFF>>, 512)
      chunks  = Session.chunk_file(content, 512)
      assert length(chunks) == 2
      assert Enum.at(chunks, 0) == content
      assert Enum.at(chunks, 1) == <<>>
    end

    test "file of 1.5x block_size produces two blocks" do
      content = :binary.copy(<<1>>, 768)   # 512 + 256
      chunks  = Session.chunk_file(content, 512)
      assert length(chunks) == 2
      assert Enum.at(chunks, 0) == :binary.copy(<<1>>, 512)
      assert Enum.at(chunks, 1) == :binary.copy(<<1>>, 256)
    end

    test "file of 2x block_size produces three blocks (two full + empty)" do
      content = :binary.copy(<<2>>, 1024)
      chunks  = Session.chunk_file(content, 512)
      assert length(chunks) == 3
      assert Enum.at(chunks, 2) == <<>>
    end

    test "reassembling all chunks reproduces the original content" do
      content = :crypto.strong_rand_bytes(3000)
      chunks  = Session.chunk_file(content, 512)
      assert IO.iodata_to_binary(chunks) == content
    end

    test "block_size of 1 produces one chunk per byte plus empty terminator for exact fit" do
      content = <<1, 2, 3>>
      chunks  = Session.chunk_file(content, 1)
      assert chunks == [<<1>>, <<2>>, <<3>>, <<>>]
    end
  end

  describe "session transfer (no options)" do
    test "transfers a small file and session exits normally" do
      content        = "hello from tftp"
      {sock, _pid}   = start_session(content)

      {session_port, packet} = session_port_from(sock)
      {block, data}          = parse_data(packet)

      assert block == 1
      assert data  == content

      send_ack(sock, session_port, 1)

      assert :gen_udp.recv(sock, 0, 200) == {:error, :timeout}
    end

    test "transfers a multi-block file in order" do
      content = :binary.copy(<<0xAB>>, 512 * 3 + 100)
      {sock, _} = start_session(content)

      {session_port, first_pkt} = session_port_from(sock)
      {1, first_data} = parse_data(first_pkt)
      send_ack(sock, session_port, 1)

      reassembled = drain_transfer_from(sock, session_port, 2, first_data)
      assert reassembled == content
    end

    test "empty content: sends a single empty DATA block and completes" do
      {sock, _}              = start_session(<<>>)
      {session_port, packet} = session_port_from(sock)
      {block, data}          = parse_data(packet)

      assert block == 1
      assert data  == <<>>

      send_ack(sock, session_port, 1)
      assert :gen_udp.recv(sock, 0, 200) == {:error, :timeout}
    end

    test "exact multiple of block_size: sends empty terminator block" do
      content                = :binary.copy(<<0xCC>>, 512)
      {sock, _}              = start_session(content)
      {session_port, packet} = session_port_from(sock)

      {1, data} = parse_data(packet)
      assert data == content
      send_ack(sock, session_port, 1)

      pkt2      = recv(sock)
      {2, data2} = parse_data(pkt2)
      assert data2 == <<>>
      send_ack(sock, session_port, 2)

      assert :gen_udp.recv(sock, 0, 200) == {:error, :timeout}
    end
  end

  defp drain_transfer_from(sock, session_port, expected_block, acc) do
    case :gen_udp.recv(sock, 0, 500) do
      {:ok, {_ip, ^session_port, packet}} ->
        {block, data} = parse_data(packet)
        assert block == expected_block, "expected DATA block #{expected_block}, got #{block}"
        send_ack(sock, session_port, block)

        if byte_size(data) < 512 do
          acc <> data
        else
          drain_transfer_from(sock, session_port, expected_block + 1, acc <> data)
        end

      {:error, :timeout} ->
        flunk("timed out waiting for DATA block #{expected_block}")
    end
  end

  describe "session transfer (with blksize option)" do
    test "sends OACK with accepted blksize before data" do
      content = "short content"
      {sock, _} = start_session(content, options: %{"blksize" => "1468", "tsize" => "0"})

      {session_port, oack_pkt} = session_port_from(sock)
      options = parse_oack(oack_pkt)

      assert options["blksize"] == "1468"
      assert options["tsize"]   == "#{byte_size(content)}"

      send_ack(sock, session_port, 0)

      data_pkt       = recv(sock)
      {1, data}      = parse_data(data_pkt)
      assert data    == content

      send_ack(sock, session_port, 1)
      assert :gen_udp.recv(sock, 0, 200) == {:error, :timeout}
    end

    test "uses negotiated block size for data blocks" do
      content   = :binary.copy(<<0xDE>>, 800)
      {sock, _} = start_session(content, options: %{"blksize" => "1468"})

      {session_port, oack_pkt} = session_port_from(sock)
      options = parse_oack(oack_pkt)
      negotiated_blksize = String.to_integer(options["blksize"])

      send_ack(sock, session_port, 0)

      data_pkt  = recv(sock)
      {1, data} = parse_data(data_pkt)
      assert byte_size(data) == 800
      assert byte_size(data) < negotiated_blksize
      assert data == content
    end

    test "caps blksize at 1468 even if client requests more" do
      content   = "small"
      {sock, _} = start_session(content, options: %{"blksize" => "9000"})

      {_session_port, oack_pkt} = session_port_from(sock)
      options = parse_oack(oack_pkt)

      assert String.to_integer(options["blksize"]) <= 1468
    end
  end
end
