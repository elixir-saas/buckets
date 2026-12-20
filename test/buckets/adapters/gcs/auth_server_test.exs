defmodule Buckets.Adapters.GCS.AuthServerTest do
  use ExUnit.Case

  alias Buckets.Adapters.GCS.AuthServer

  defmodule StaticCloud do
    use Buckets.Cloud, otp_app: :buckets
  end

  describe "dynamic config" do
    setup :stub_google

    test "fetches one token for several requests" do
      TestCloud.with_config(gcs_config("x@example.com"), fn ->
        assert {:ok, object} = TestCloud.insert("priv/simple.pdf")
        object = %{object | data: nil}

        assert {:ok, "token-x@example.com"} = TestCloud.read(object)
        assert {:ok, "token-x@example.com"} = TestCloud.read(object)
      end)

      assert token_requests() == ["x@example.com"]
    end

    test "reuses the token when the same credentials are configured again" do
      for _ <- 1..2 do
        TestCloud.with_config(gcs_config("x@example.com"), fn ->
          assert {:ok, "token-x@example.com"} = TestCloud.read(gcs_object(TestCloud))
        end)
      end

      assert token_requests() == ["x@example.com"]
    end

    test "keeps a token for each credentials when switching between them" do
      for email <- ["x@example.com", "y@example.com", "x@example.com"] do
        TestCloud.put_dynamic_config(gcs_config(email))
        assert TestCloud.read(gcs_object(TestCloud)) == {:ok, "token-#{email}"}
      end

      assert token_requests() == ["x@example.com", "y@example.com"]
    end

    test "fetches a new token when the one kept in the process has expired" do
      TestCloud.with_config(gcs_config("x@example.com"), fn ->
        assert {:ok, "token-x@example.com"} = TestCloud.read(gcs_object(TestCloud))

        # The process keeps the token with its expiry time, and there is no other way to
        # make it expire, so this depends on how it is kept.
        for {{Buckets.Adapters.GCS, _credentials} = key, {token, _expires_at}} <- Process.get() do
          Process.put(key, {token, 0})
        end

        assert {:ok, "token-x@example.com"} = TestCloud.read(gcs_object(TestCloud))
      end)

      assert token_requests() == ["x@example.com", "x@example.com"]
    end

    test "does not start any process" do
      links = Process.info(self(), :links)

      TestCloud.with_config(gcs_config("x@example.com"), fn ->
        assert {:ok, "token-x@example.com"} = TestCloud.read(gcs_object(TestCloud))
      end)

      assert Process.info(self(), :links) == links
    end

    test "keeps objects usable in other processes" do
      object =
        in_new_process(fn ->
          TestCloud.put_dynamic_config(gcs_config("x@example.com"))
          {:ok, object} = TestCloud.insert("priv/simple.pdf")
          %{object | data: nil}
        end)

      assert {:ok, "token-x@example.com"} = TestCloud.read(object)
      assert token_requests() == ["x@example.com", "x@example.com"]
    end

    test "accepts a config returned by config/0" do
      TestCloud.with_config(gcs_config("x@example.com"), fn ->
        config = Keyword.put(TestCloud.config(), :bucket, "other-bucket")

        assert TestCloud.with_config(config, fn -> TestCloud.config()[:bucket] end) ==
                 "other-bucket"
      end)
    end

    test "returns an error for invalid credentials" do
      config = [
        adapter: Buckets.Adapters.GCS,
        bucket: "test-bucket",
        service_account_credentials: ~s({"private_key": "secret-key")
      ]

      TestCloud.with_config(config, fn ->
        assert {:error, {:json_decode_error, _}} = TestCloud.read(gcs_object(TestCloud))
      end)
    end
  end

  describe "static config" do
    setup :stub_google

    setup do
      put_static_config("a@example.com")
    end

    # Each request is made by another process, so only the server can share the token
    test "fetches one token for several requests when the cloud is supervised" do
      start_supervised!(StaticCloud)

      for _ <- 1..3 do
        assert {:ok, "token-a@example.com"} =
                 in_new_process(fn -> StaticCloud.read(gcs_object(StaticCloud)) end)
      end

      assert token_requests() == ["a@example.com"]
    end

    test "fetches one token for stored objects when the cloud is supervised" do
      start_supervised!(StaticCloud)

      assert {:ok, object} = in_new_process(fn -> StaticCloud.insert("priv/simple.pdf") end)

      assert {:ok, "token-a@example.com"} =
               in_new_process(fn -> StaticCloud.read(%{object | data: nil}) end)

      assert token_requests() == ["a@example.com"]
    end

    test "fetches one token when many processes ask for it at once" do
      start_supervised!(StaticCloud)
      hold_token_requests()

      tasks = for _ <- 1..20, do: Task.async(fn -> StaticCloud.read(gcs_object(StaticCloud)) end)

      # The server is fetching the token for the first process, the rest are waiting for it
      assert_receive {:token_request, "a@example.com", server}, 2000
      wait_until(fn -> Process.info(server, :message_queue_len) == {:message_queue_len, 19} end)
      release_token_requests(server)

      assert Task.await_many(tasks) == List.duplicate({:ok, "token-a@example.com"}, 20)
      assert token_requests() == []
    end

    test "returns the error of the server" do
      put_static_config("rejected@example.com")
      start_supervised!(StaticCloud)

      for _ <- 1..2 do
        assert {:error, {:http_error, 400, _}} = StaticCloud.read(gcs_object(StaticCloud))
      end

      assert token_requests() == ["rejected@example.com", "rejected@example.com"]
    end

    test "uses the token for the credentials of the config, not the ones of the server" do
      start_supervised!(StaticCloud)
      assert {:ok, "token-a@example.com"} = StaticCloud.read(gcs_object(StaticCloud))

      config =
        Keyword.merge(
          StaticCloud.config(),
          Keyword.take(gcs_config("b@example.com"), [:service_account_credentials])
        )

      object = Buckets.Object.new("uuid", "simple.pdf", location: {"uuid/simple.pdf", config})

      assert {:ok, "token-b@example.com"} = Buckets.get("uuid/simple.pdf", config)
      assert {:ok, "token-b@example.com"} = StaticCloud.read(object)
      assert token_requests() == ["a@example.com", "b@example.com"]
    end

    test "can be used as the base of a dynamic config" do
      start_supervised!(StaticCloud)

      config =
        Keyword.merge(
          StaticCloud.config(),
          Keyword.take(gcs_config("b@example.com"), [:service_account_credentials])
        )

      StaticCloud.with_config(config, fn ->
        assert {:ok, "token-b@example.com"} = StaticCloud.read(gcs_object(StaticCloud))
      end)
    end

    test "keeps using the credentials of stored objects after the credentials changed" do
      start_supervised!(StaticCloud)
      assert {:ok, object} = StaticCloud.insert("priv/simple.pdf")
      stop_supervised!(StaticCloud)

      put_static_config("b@example.com")
      start_supervised!(StaticCloud)

      assert {:ok, "token-a@example.com"} = StaticCloud.read(%{object | data: nil})
      assert {:ok, "token-b@example.com"} = StaticCloud.read(gcs_object(StaticCloud))
      assert token_requests() == ["a@example.com", "a@example.com", "b@example.com"]
    end

    test "uses the new server after the supervisor restarted it" do
      start_supervised!(StaticCloud)
      config = StaticCloud.config()

      assert {:ok, "token-a@example.com"} = StaticCloud.read(gcs_object(StaticCloud))
      assert_receive {:token_request, "a@example.com", old_server}
      assert old_server == AuthServer.whereis(config)

      Process.exit(old_server, :kill)
      wait_until(fn -> AuthServer.whereis(config) != old_server end)
      new_server = AuthServer.whereis(config)

      assert {:ok, "token-a@example.com"} = StaticCloud.read(gcs_object(StaticCloud))
      assert_receive {:token_request, "a@example.com", ^new_server}
      assert token_requests() == []
    end

    test "reads stored objects after the server stopped" do
      start_supervised!(StaticCloud)
      assert {:ok, object} = StaticCloud.insert("priv/simple.pdf")
      stop_supervised!(StaticCloud)

      assert {:ok, "token-a@example.com"} = StaticCloud.read(%{object | data: nil})
      assert token_requests() == ["a@example.com", "a@example.com"]
    end

    test "gets a token itself when the server stops during a request" do
      start_supervised!(StaticCloud)
      hold_token_requests()

      %{pid: task_pid} = task = Task.async(fn -> StaticCloud.read(gcs_object(StaticCloud)) end)
      assert_receive {:token_request, "a@example.com", server}, 2000
      refute server == task_pid

      release_token_requests()
      Process.exit(server, :kill)

      assert {:ok, "token-a@example.com"} = Task.await(task)
      assert_received {:token_request, "a@example.com", ^task_pid}
    end

    test "fetches one token per process when the cloud is not supervised" do
      put_static_config("z@example.com")

      for _ <- 1..2 do
        assert {:ok, "token-z@example.com"} = StaticCloud.read(gcs_object(StaticCloud))
      end

      assert {:ok, "token-z@example.com"} =
               in_new_process(fn -> StaticCloud.read(gcs_object(StaticCloud)) end)

      assert token_requests() == ["z@example.com", "z@example.com"]
    end
  end

  describe "credentials from a file" do
    setup :stub_google

    @tag :tmp_dir
    test "uses the token of each file", %{tmp_dir: dir} do
      x = write_credentials(dir, "x.json", "x@example.com")
      y = write_credentials(dir, "y.json", "y@example.com")

      for {path, email} <- [{x, "x@example.com"}, {y, "y@example.com"}, {x, "x@example.com"}] do
        TestCloud.with_config(gcs_path_config(path), fn ->
          assert TestCloud.read(gcs_object(TestCloud)) == {:ok, "token-#{email}"}
        end)
      end

      assert token_requests() == ["x@example.com", "y@example.com"]
    end

    @tag :tmp_dir
    test "fetches a new token when the file was replaced", %{tmp_dir: dir} do
      path = write_credentials(dir, "credentials.json", "x@example.com")

      TestCloud.with_config(gcs_path_config(path), fn ->
        assert {:ok, "token-x@example.com"} = TestCloud.read(gcs_object(TestCloud))

        write_credentials(dir, "credentials.json", "y@example.com")
        assert {:ok, "token-y@example.com"} = TestCloud.read(gcs_object(TestCloud))
      end)

      assert token_requests() == ["x@example.com", "y@example.com"]
    end

    @tag :tmp_dir
    test "uses the token of the file of the config, not the one of the server", %{tmp_dir: dir} do
      x = write_credentials(dir, "x.json", "x@example.com")
      y = write_credentials(dir, "y.json", "y@example.com")
      put_static_config(gcs_path_config(x))
      start_supervised!(StaticCloud)

      assert {:ok, "token-x@example.com"} =
               in_new_process(fn -> StaticCloud.read(gcs_object(StaticCloud)) end)

      assert {:ok, "token-y@example.com"} =
               in_new_process(fn ->
                 StaticCloud.with_config(gcs_path_config(y), fn ->
                   StaticCloud.read(gcs_object(StaticCloud))
                 end)
               end)

      assert token_requests() == ["x@example.com", "y@example.com"]
    end

    @tag :tmp_dir
    test "reads the file again when the server fetches a new token", %{tmp_dir: dir} do
      path = write_credentials(dir, "credentials.json", "a@example.com")
      put_static_config(gcs_path_config(path))
      start_supervised!(StaticCloud)
      read = fn -> in_new_process(fn -> StaticCloud.read(gcs_object(StaticCloud)) end) end

      assert {:ok, "token-a@example.com"} = read.()

      write_credentials(dir, "credentials.json", "b@example.com")
      assert {:ok, "token-a@example.com"} = read.()

      # There is no way to wait for the token to expire
      :sys.replace_state(AuthServer.whereis(StaticCloud.config()), &%{&1 | expires_at: 0})
      assert {:ok, "token-b@example.com"} = read.()

      assert token_requests() == ["a@example.com", "b@example.com"]
    end
  end

  ## Helpers

  # Answers token requests with a token that names the service account, and
  # storage requests with the token they were sent.
  defp stub_google(_context) do
    test_pid = self()
    default_options = Req.default_options()

    Req.default_options(
      plug: fn
        %{host: "oauth2.googleapis.com"} = conn ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          %{"assertion" => jwt} = URI.decode_query(body)
          email = JOSE.JWT.peek_payload(jwt).fields["iss"]

          send(test_pid, {:token_request, email, self()})

          if :persistent_term.get({__MODULE__, :hold_token_requests}, false) do
            receive do
              :release -> :ok
            end
          end

          if email == "rejected@example.com" do
            Plug.Conn.send_resp(conn, 400, "rejected")
          else
            Req.Test.json(conn, %{access_token: "token-#{email}"})
          end

        %{host: "storage.googleapis.com"} = conn ->
          ["Bearer " <> token] = Plug.Conn.get_req_header(conn, "authorization")
          Plug.Conn.send_resp(conn, 200, token)
      end
    )

    on_exit(fn -> Application.put_env(:req, :default_options, default_options) end)
  end

  # Makes token requests wait until they are released
  defp hold_token_requests() do
    :persistent_term.put({__MODULE__, :hold_token_requests}, true)
    on_exit(fn -> :persistent_term.erase({__MODULE__, :hold_token_requests}) end)
  end

  defp release_token_requests(request_pid \\ nil) do
    :persistent_term.erase({__MODULE__, :hold_token_requests})
    if request_pid, do: send(request_pid, :release)
  end

  defp wait_until(fun, deadline \\ System.monotonic_time(:millisecond) + 5000) do
    cond do
      fun.() ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("the condition did not become true")

      true ->
        Process.sleep(1)
        wait_until(fun, deadline)
    end
  end

  defp in_new_process(fun), do: fun |> Task.async() |> Task.await()

  defp token_requests() do
    receive do
      {:token_request, email, _pid} -> [email | token_requests()]
    after
      0 -> []
    end
  end

  defp put_static_config(email) when is_binary(email), do: put_static_config(gcs_config(email))

  defp put_static_config(config) do
    Application.put_env(:buckets, StaticCloud, config)
    on_exit(fn -> Application.delete_env(:buckets, StaticCloud) end)
  end

  defp write_credentials(dir, name, email) do
    path = Path.join(dir, name)
    File.write!(path, credentials_json(email))
    path
  end

  defp gcs_path_config(path) do
    [adapter: Buckets.Adapters.GCS, bucket: "test-bucket", service_account_path: path]
  end

  defp gcs_config(email) do
    [
      adapter: Buckets.Adapters.GCS,
      bucket: "test-bucket",
      service_account_credentials: credentials_json(email)
    ]
  end

  defp credentials_json(email) do
    {_type, pem} = private_key() |> JOSE.JWK.to_pem()
    Jason.encode!(%{"client_email" => email, "private_key" => pem})
  end

  # Generating a key is slow, and the tests don't depend on its value.
  defp private_key() do
    with nil <- :persistent_term.get({__MODULE__, :key}, nil) do
      key = JOSE.JWK.generate_key({:rsa, 2048})
      :persistent_term.put({__MODULE__, :key}, key)
      key
    end
  end

  defp gcs_object(cloud_module) do
    Buckets.Object.new("uuid", "simple.pdf", location: {"uuid/simple.pdf", cloud_module})
  end
end
