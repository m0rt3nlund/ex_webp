defmodule ExWebpTest do
  use ExUnit.Case
  doctest ExWebp

  setup_all do
    {:ok, content: File.read!("./test/assets/images/sample.bmp")}
  end

  test "Lossless", %{content: image_content} do
    assert {:ok, _image} = ExWebp.encode(image_content, quality: 1, lossless: true)
  end

  test "Lossless cropped", %{content: image_content} do
    assert {:ok, image_data} =
             ExWebp.encode(image_content,
               lossless: true,
               crop: %{x: 800, y: 100, width: 100, height: 100}
             )
  end

  describe "errors instead of crashes" do
    test "invalid input", %{content: image} do
      assert {:error, "Image data must be a binary"} = ExWebp.encode(nil, [])
      assert {:error, "Options must be a keyword list"} = ExWebp.encode(image, %{quality: 1})
      assert {:error, "Options must be a keyword list"} = ExWebp.encode(image, [1])
      assert {:error, _} = ExWebp.encode("not an image", [])
      assert {:error, "Invalid quality" <> _} = ExWebp.encode(image, quality: 101)
      assert {:error, "Invalid quality" <> _} = ExWebp.encode(image, quality: "50")
      assert {:error, "Invalid width" <> _} = ExWebp.encode(image, width: 1.5, height: 10)
      assert {:error, "Invalid height" <> _} = ExWebp.encode(image, width: 10, height: 100_000)
      assert {:error, "Invalid resize_percent" <> _} = ExWebp.encode(image, resize_percent: "1")
      assert {:error, "Invalid crop" <> _} = ExWebp.encode(image, crop: %{x: 1})

      assert {:error, "Invalid crop" <> _} =
               ExWebp.encode(image, crop: %{x: 1.0, y: 0, width: 1, height: 1})

      assert {:error, "EXIF must be" <> _} = ExWebp.encode(image, exif: 123)
      assert {:error, "Unknown EXIF key" <> _} = ExWebp.encode(image, exif: %{nope: 1})
    end

    test "sizes the image can't have", %{content: image} do
      assert {:error, "Invalid image size" <> _} = ExWebp.encode(image, resize_percent: 0.001)
      assert {:error, "Invalid image size" <> _} = ExWebp.encode(image, resize_percent: 10_000)

      assert {:error, "Invalid image size" <> _} =
               ExWebp.encode(image, crop: %{x: 100_000, y: 0, width: 10, height: 10})
    end

    test "integers are accepted where the NIF wants floats", %{content: image} do
      assert {:ok, _} = ExWebp.encode(image, quality: 50, resize_percent: 10)
    end

    test "decode", %{content: image} do
      {:ok, webp} = ExWebp.encode(image, quality: 50)
      assert {:ok, pixels} = ExWebp.decode(webp)
      assert is_binary(pixels)
      assert {:error, "Invalid WebP data"} = ExWebp.decode(nil)
      assert {:error, "Invalid WebP data"} = ExWebp.decode("nope")
      assert {:error, _} = ExWebp.decode(binary_part(webp, 0, div(byte_size(webp), 2)))
    end
  end
end
