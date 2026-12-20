defmodule Buckets.CloudTest do
  use ExUnit.Case

  @skip_unless_gcs Application.compile_env(:buckets, TestCloud.GCS) == nil and
                     "requires credentials in secret/gcs"
  @skip_unless_s3 Application.compile_env(:buckets, TestCloud.S3) == nil and
                    "requires credentials in secret/s3"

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

  describe "live_upload/2" do
    setup do
      TestCloud.put_dynamic_config(
        adapter: Buckets.Adapters.Volume,
        bucket: System.tmp_dir!(),
        base_url: "http://localhost:4000",
        path: "test/objects",
        uploader: "S3"
      )

      entry = %Phoenix.LiveView.UploadEntry{
        uuid: Ecto.UUID.generate(),
        client_name: "simple.pdf",
        client_type: "application/pdf",
        client_size: 3028
      }

      {:ok, meta} = TestCloud.live_upload(entry)

      # Stand in for the browser, which uploads straight to the signed URL.
      path = Path.join(System.tmp_dir!(), meta.url.location.path)
      File.mkdir_p!(Path.dirname(path))
      File.cp!("priv/simple.pdf", path)

      %{meta: meta, object: Buckets.Object.from_upload({%{entry | done?: true}, meta})}
    end

    test "returns a signed upload url and the uploader", %{meta: meta} do
      assert meta.uploader == "S3"
      assert to_string(meta.url) =~ "verb=PUT"
    end

    test "stores the resolved cloud config in the location", %{object: object} do
      assert object.stored?
      assert object.location.config == TestCloud.config()
    end

    test "returns an object that can be read, signed and deleted", %{object: object} do
      assert {:ok, data} = TestCloud.read(object)
      assert data == File.read!("priv/simple.pdf")

      # A download url, even though the object came from an upload url
      assert {:ok, signed_url} = TestCloud.url(object)
      refute to_string(signed_url) =~ "verb=PUT"

      assert {:ok, %{stored?: false}} = TestCloud.delete(object)
      assert {:error, _reason} = TestCloud.read(object)
    end
  end

  describe "url/2" do
    test "returns the location of the object" do
      {:ok, object} = TestCloud.insert("priv/simple.pdf")

      assert {:ok, signed_url} = TestCloud.url(object, for_upload: true)
      assert signed_url.location == object.location
    end
  end
end
