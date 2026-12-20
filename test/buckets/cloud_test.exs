defmodule Buckets.CloudTest do
  use ExUnit.Case

  @skip_unless_gcs Application.compile_env(:buckets, TestCloud.GCS) == nil and
                     "requires credentials in secret/gcs"
  @skip_unless_s3 Application.compile_env(:buckets, TestCloud.S3) == nil and
                    "requires credentials in secret/s3"

  describe "expires_in" do
    setup do
      TestCloud.put_dynamic_config(
        adapter: Buckets.Adapters.S3,
        bucket: "test-bucket",
        region: "us-east-1",
        access_key_id: "test-key",
        secret_access_key: "test-secret",
        path: "test/objects",
        uploader: "S3"
      )

      object = Buckets.Object.from_file("priv/simple.pdf")
      location = Buckets.Location.new("test/objects/simple.pdf", TestCloud.config())

      entry = %Phoenix.LiveView.UploadEntry{
        uuid: Ecto.UUID.generate(),
        client_name: "simple.pdf",
        client_type: "application/pdf",
        client_size: 3028
      }

      %{object: %{object | location: location}, entry: entry}
    end

    test "is passed through url/2", %{object: object} do
      assert expires(TestCloud.url(object)) == "60"
      assert expires(TestCloud.url(object, expires_in: 300)) == "300"
      assert expires(TestCloud.url(object, expires_in: 300, for_upload: true)) == "300"
    end

    test "is passed through live_upload/2", %{entry: entry} do
      assert {:ok, %{url: url}} = TestCloud.live_upload(entry)
      assert expires({:ok, url}) == "900"

      assert {:ok, %{url: url}} = TestCloud.live_upload(entry, expires_in: 300)
      assert expires({:ok, url}) == "300"
    end

    defp expires({:ok, signed_url}) do
      %{query: query} = URI.parse(to_string(signed_url))
      URI.decode_query(query)["X-Amz-Expires"]
    end
  end

  describe "insert/2" do
    @tag :live
    @tag :live_gcs
    @tag skip: @skip_unless_gcs

    test "inserts path to google" do
      assert {:ok, %{stored?: true} = object} =
               TestCloud.GCS.insert("priv/simple.pdf")

      assert object.uuid != nil
      assert object.filename == "simple.pdf"
      assert object.data == {:file, "priv/simple.pdf"}
      assert object.metadata == %{content_type: "application/pdf", content_size: 3028}
      assert object.location.path =~ "test/objects/"

      object = %{object | data: nil}

      assert {:ok, object} = TestCloud.GCS.load(object, to: {:tmp, "_scope"})
      assert {:file, _path} = object.data

      assert {:ok, object} = TestCloud.GCS.load(object, force: true)
      assert {:data, _data} = object.data
    end

    @tag :live
    @tag :live_s3
    @tag skip: @skip_unless_s3

    test "inserts path to amazon" do
      assert {:ok, %{stored?: true} = object} =
               TestCloud.S3.insert("priv/simple.pdf")

      assert object.uuid != nil
      assert object.filename == "simple.pdf"
      assert object.data == {:file, "priv/simple.pdf"}
      assert object.metadata == %{content_type: "application/pdf", content_size: 3028}
      assert object.location.path =~ "test/objects/"

      object = %{object | data: nil}

      assert {:ok, object} = TestCloud.S3.load(object, to: {:tmp, "_scope"})
      assert {:file, _path} = object.data

      assert {:ok, object} = TestCloud.S3.load(object, force: true)
      assert {:data, _data} = object.data
    end

    test "inserts path" do
      assert {:ok, %{stored?: true} = object} = TestCloud.insert("priv/simple.pdf")

      assert object.uuid != nil
      assert object.filename == "simple.pdf"
      assert object.data == {:file, "priv/simple.pdf"}
      assert object.metadata == %{content_type: "application/pdf", content_size: 3028}
      assert object.location.path =~ "test/objects/"
    end

    test "inserts path with custom config" do
      custom_config = [
        adapter: Buckets.Adapters.Volume,
        bucket: System.tmp_dir!(),
        path: "test_other/objects"
      ]

      assert {:ok, %{stored?: true} = object} =
               TestCloud.with_config(custom_config, fn ->
                 TestCloud.insert("priv/simple.pdf")
               end)

      assert object.uuid != nil
      assert object.filename == "simple.pdf"
      assert object.data == {:file, "priv/simple.pdf"}
      assert object.metadata == %{content_type: "application/pdf", content_size: 3028}
      assert object.location.path =~ "test_other/objects/"
    end

    test "inserts and copies object" do
      assert {:ok, %{stored?: true} = object} = TestCloud.insert("priv/simple.pdf")

      dest_path = "test/objects/copied/simple_copy.pdf"
      assert {:ok, %{stored?: true} = copied} = TestCloud.copy(object, dest_path)

      assert copied.uuid != object.uuid
      assert copied.filename == "simple_copy.pdf"
      assert copied.data == nil
      assert copied.location.path == dest_path

      # Both objects should be readable
      assert {:ok, original_data} = TestCloud.read(object)
      assert {:ok, copied_data} = TestCloud.read(copied)
      assert original_data == copied_data
    end

    test "inserts object" do
      object = Buckets.Object.from_file("priv/simple.pdf")

      assert {:ok, %{stored?: true} = object} = TestCloud.insert(object)

      assert object.uuid != nil
      assert object.filename == "simple.pdf"
      assert object.data == {:file, "priv/simple.pdf"}
      assert object.metadata == %{content_type: "application/pdf", content_size: 3028}
      assert object.location.path =~ "test/objects/"
    end
  end
end
