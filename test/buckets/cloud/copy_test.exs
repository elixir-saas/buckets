defmodule Buckets.Cloud.CopyTest do
  use ExUnit.Case

  describe "copy/2 with S3 objects" do
    @source_path "test/objects/source.pdf"
    @destination_path "test/objects/destination.pdf"

    setup do
      test_pid = self()

      Buckets.HTTPStub.stub(fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        [authorization] = Plug.Conn.get_req_header(conn, "authorization")
        [_match, access_key_id] = Regex.run(~r{Credential=([^/]+)/}, authorization)

        send(
          test_pid,
          {:request,
           %{
             method: conn.method,
             host: conn.host,
             path: conn.request_path,
             access_key_id: access_key_id,
             copy_source: Plug.Conn.get_req_header(conn, "x-amz-copy-source"),
             body: body
           }}
        )

        case conn.method do
          "GET" -> Plug.Conn.send_resp(conn, 200, "source data")
          "PUT" -> Plug.Conn.send_resp(conn, 200, "")
        end
      end)
    end

    test "copies on the server when the config differs in key order, :path and :uploader" do
      source_config = s3_config()
      dest_config = s3_config(path: "other/path", uploader: "S3")

      assert {:ok, copied} = copy(Enum.reverse(source_config), dest_config)

      assert copied.location.path == @destination_path

      assert requests() == [
               %{
                 method: "PUT",
                 host: "a.example.test",
                 path: "/shared-bucket/#{@destination_path}",
                 access_key_id: "test-key",
                 copy_source: ["/shared-bucket/#{@source_path}"],
                 body: ""
               }
             ]
    end

    for {key, value} <- [
          endpoint_url: "https://b.example.test",
          bucket: "other-bucket",
          region: "eu-west-1",
          access_key_id: "other-key"
        ] do
      test "downloads and uploads when only #{inspect(key)} differs" do
        source_config = s3_config()
        dest_config = s3_config([{unquote(key), unquote(value)}])

        assert {:ok, copied} = copy(source_config, dest_config)

        assert copied.location.config == dest_config

        assert requests() == [
                 %{
                   method: "GET",
                   host: "a.example.test",
                   path: "/shared-bucket/#{@source_path}",
                   access_key_id: "test-key",
                   copy_source: [],
                   body: ""
                 },
                 %{
                   method: "PUT",
                   host: URI.parse(dest_config[:endpoint_url]).host,
                   path: "/#{dest_config[:bucket]}/#{@destination_path}",
                   access_key_id: dest_config[:access_key_id],
                   copy_source: [],
                   body: "source data"
                 }
               ]
      end
    end

    defp s3_config(opts \\ []) do
      config =
        [
          adapter: Buckets.Adapters.S3,
          bucket: "shared-bucket",
          region: "us-east-1",
          endpoint_url: "https://a.example.test",
          access_key_id: "test-key",
          secret_access_key: "test-secret",
          path: "test/objects"
        ]
        |> Keyword.merge(opts)

      TestCloud.with_config(config, &TestCloud.config/0)
    end

    # The object is stored with the source config, and copied with the config of TestCloud
    defp copy(source_config, dest_config) do
      object = Buckets.Object.new("uuid", "source.pdf", location: {@source_path, source_config})

      TestCloud.with_config(dest_config, fn ->
        TestCloud.copy(object, @destination_path)
      end)
    end

    defp requests() do
      receive do
        {:request, request} -> [request | requests()]
      after
        0 -> []
      end
    end
  end
end
