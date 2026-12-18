defmodule ExWebp.ExifTest do
  use ExUnit.Case, async: true

  # Adding EXIF only rewrites the container, so it should be very cheap compared to encoding
  @iterations 200
  @max_avg_microseconds 5_000

  @fields %{
    make: "Maskon",
    model: "mvision",
    software: "mvision_app",
    image_description: "Job 123",
    orientation: 1,
    date_time_original: ~U[2026-10-30 13:45:10Z],
    user_comment: "reference=store",
    gps_latitude: 59.9139,
    gps_longitude: -10.7522,
    gps_altitude: 12.5
  }

  setup_all do
    bmp = File.read!("./test/assets/images/sample.bmp")
    {:ok, lossy} = ExWebp.encode(bmp, quality: 50)
    {:ok, lossless} = ExWebp.encode(bmp, lossless: true)
    {:ok, lossy: lossy, lossless: lossless, bmp: bmp}
  end

  defp avg_microseconds(fun) do
    {total, _} = :timer.tc(fn -> for _ <- 1..@iterations, do: fun.() end)
    total / @iterations
  end

  describe "round trip" do
    test "lossy image without VP8X", %{lossy: webp} do
      assert :error = ExWebp.get_exif(webp)
      assert {:ok, with_exif} = ExWebp.put_exif(webp, @fields)
      assert {:ok, exif} = ExWebp.get_exif(with_exif)

      assert exif.make == "Maskon"
      assert exif.software == "mvision_app"
      assert exif.orientation == 1
      assert exif.date_time_original == "2026:10:30 13:45:10"
      assert exif.user_comment == "reference=store"
      assert_in_delta exif.gps_latitude, 59.9139, 0.0001
      assert_in_delta exif.gps_longitude, -10.7522, 0.0001
      assert_in_delta exif.gps_altitude, 12.5, 0.001
    end

    test "lossless image with string keys", %{lossless: webp} do
      assert {:ok, with_exif} = ExWebp.put_exif(webp, %{"Make" => "Maskon"})
      assert {:ok, %{make: "Maskon"}} = ExWebp.get_exif(with_exif)
    end

    test "image still decodes with the same pixels", %{lossless: webp} do
      assert {:ok, with_exif} = ExWebp.put_exif(webp, @fields)
      assert {:ok, original} = ExWebp.decode(webp)
      assert {:ok, ^original} = ExWebp.decode(with_exif)
    end

    test "replaces existing exif and keeps VP8X valid", %{lossy: webp} do
      {:ok, first} = ExWebp.put_exif(webp, %{make: "One", model: "x"})
      {:ok, second} = ExWebp.put_exif(first, %{make: "Two"})

      assert {:ok, %{make: "Two"} = exif} = ExWebp.get_exif(second)
      refute Map.has_key?(exif, :model)

      {:ok, chunks} = ExWebp.Container.chunks(second)
      assert [{"VP8X", <<flags, 0::24, _::binary>>} | _] = chunks
      assert Bitwise.band(flags, 0x08) == 0x08
      assert Enum.count(chunks, &match?({"EXIF", _}, &1)) == 1
    end

    test "VP8X canvas matches the image", %{lossless: webp, bmp: bmp} do
      {:ok, with_exif} = ExWebp.put_exif(webp, %{make: "x"})

      {:ok, [{"VP8X", <<_, 0::24, w::24-little, h::24-little>>} | _]} =
        ExWebp.Container.chunks(with_exif)

      <<"BM", _::binary-size(16), bmp_w::32-little, bmp_h::32-little-signed, _::binary>> = bmp
      assert {w + 1, h + 1} == {bmp_w, abs(bmp_h)}
    end

    test "encode/2 with the :exif option", %{bmp: bmp} do
      assert {:ok, webp} = ExWebp.encode(bmp, quality: 50, exif: %{make: "Maskon"})
      assert {:ok, %{make: "Maskon"}} = ExWebp.get_exif(webp)
    end

    test "accepts a ready made binary", %{lossy: webp} do
      {:ok, tiff} = ExWebp.Exif.encode(%{make: "Maskon"})
      assert {:ok, with_exif} = ExWebp.put_exif(webp, tiff)
      assert {:ok, ^tiff} = ExWebp.get_exif_binary(with_exif)
    end
  end

  describe "detections" do
    defp detections(count) do
      for i <- 1..count do
        base = %{
          class: "cod",
          confidence: 0.93456789 - i / 10_000,
          x: i * 1.0,
          y: 40.55555,
          width: 200,
          height: 90
        }

        # Detections with a segment also carry the area of their shape
        if rem(i, 2) == 0, do: Map.put(base, :area, 12_345.678), else: base
      end
    end

    test "round trip with area and comment", %{lossy: webp} do
      input = detections(4)

      assert {:ok, with_exif} =
               ExWebp.put_exif(webp, %{detections: input, user_comment: "Job 123", make: "M"})

      assert {:ok, %{detections: output, user_comment: "Job 123", make: "M"}} =
               ExWebp.get_exif(with_exif)

      assert length(output) == 4
      assert [%{class: "cod", x: 1.0, width: 200}, %{area: 12_345.678} | _] = output
      assert_in_delta hd(output).confidence, 0.9345, 0.0001
      refute Map.has_key?(hd(output), :area)
    end

    test "without a comment and with string and unknown keys", %{lossy: webp} do
      detections = [%{"class" => "cod", "tracking_id" => 7}]
      assert {:ok, with_exif} = ExWebp.put_exif(webp, %{"detections" => detections})
      assert {:ok, exif} = ExWebp.get_exif(with_exif)
      assert exif.detections == [%{"tracking_id" => 7, class: "cod"}]
      refute Map.has_key?(exif, :user_comment)
    end

    test "empty list", %{lossy: webp} do
      assert {:ok, with_exif} = ExWebp.put_exif(webp, %{detections: []})
      assert {:ok, %{detections: []}} = ExWebp.get_exif(with_exif)
    end

    test "a plain comment is not mistaken for detections", %{lossy: webp} do
      {:ok, with_exif} = ExWebp.put_exif(webp, %{user_comment: ~s({"detections": 1})})
      assert {:ok, %{user_comment: ~s({"detections": 1})}} = ExWebp.get_exif(with_exif)
    end

    test "invalid and too large", %{lossy: webp} do
      assert {:error, "Invalid value for EXIF key `detections`, must be a list of maps"} =
               ExWebp.put_exif(webp, %{detections: :nope})

      assert {:error, "Invalid detection at index 0, values must be JSON encodable"} =
               ExWebp.put_exif(webp, %{detections: [%{at: self()}]})

      assert {:error, "Invalid detection at index 1, must be a map"} =
               ExWebp.put_exif(webp, %{detections: [%{class: "cod"}, "cod"]})

      assert {:error, "Invalid detection at index 0, values must be JSON encodable"} =
               ExWebp.put_exif(webp, %{detections: [%{{:a, 1} => 1}]})

      assert {:error, "Invalid detection at index 0, values must be JSON encodable"} =
               ExWebp.put_exif(webp, %{detections: [%{at: ~D[2026-01-01]}]})

      assert {:error, "Invalid value for EXIF key `detections`, must be a list of maps"} =
               ExWebp.put_exif(webp, %{detections: [%{class: "cod"} | :improper]})

      assert {:error, "Invalid value for EXIF key `detections`, strings must be valid UTF-8"} =
               ExWebp.put_exif(webp, %{detections: [%{class: <<255>>}]})

      assert {:error, "Invalid value for EXIF key `user_comment`"} =
               ExWebp.put_exif(webp, %{detections: [], user_comment: 123})

      assert {:error, "EXIF data is too large" <> _} =
               ExWebp.put_exif(webp, %{detections: detections(2_000)})
    end

    test "100 detections fit and are fast to add", %{lossless: webp} do
      input = detections(100)
      {:ok, tiff} = ExWebp.Exif.encode(%{detections: input})

      avg = avg_microseconds(fn -> {:ok, _} = ExWebp.put_exif(webp, %{detections: input}) end)
      {:ok, with_exif} = ExWebp.put_exif(webp, %{detections: input})
      {_, decoded} = :timer.tc(fn -> ExWebp.get_exif(with_exif) end)

      IO.puts("""

      100 detections: #{byte_size(tiff)} B of EXIF
        put_exif  #{Float.round(avg, 1)} µs (average of #{@iterations} runs)
        get_exif  #{elem(:timer.tc(fn -> ExWebp.get_exif(with_exif) end), 0)} µs (single run)
      """)

      assert {:ok, %{detections: list}} = decoded
      assert length(list) == 100
      assert avg < @max_avg_microseconds
    end
  end

  describe "errors" do
    test "unknown key, invalid value and empty map", %{lossy: webp} do
      assert {:error, "Unknown EXIF key `nope`"} = ExWebp.put_exif(webp, %{nope: 1})
      assert {:error, "Invalid value for EXIF key `make`"} = ExWebp.put_exif(webp, %{make: 1})
      assert {:error, "No EXIF fields provided"} = ExWebp.put_exif(webp, %{})
    end

    test "not a WebP" do
      assert {:error, "Invalid WebP data"} = ExWebp.put_exif("nope", %{make: "x"})
      assert {:error, "Invalid WebP data"} = ExWebp.put_exif(nil, %{make: "x"})
      assert {:error, "Invalid WebP data"} = ExWebp.get_exif(nil)

      assert {:error, "Invalid WebP data"} =
               ExWebp.put_exif("RIFF" <> <<12::32-little>> <> "WEBPVP8X" <> <<0::32>>, %{
                 make: "x"
               })
    end

    test "invalid arguments and values", %{lossy: webp} do
      assert {:error, "EXIF must be a map of fields or a binary"} = ExWebp.put_exif(webp, 123)
      assert {:error, "EXIF fields must be a map"} = ExWebp.Exif.encode(make: "x")
      assert {:error, "Unknown EXIF key `{:a, 1}`"} = ExWebp.Exif.encode(%{{:a, 1} => 1})

      assert {:error, "Invalid value for EXIF key `orientation`"} =
               ExWebp.Exif.encode(%{orientation: 9})

      assert {:error, "Invalid value for EXIF key `gps_latitude`"} =
               ExWebp.Exif.encode(%{gps_latitude: 91})

      assert {:error, "Invalid value for EXIF key `gps_longitude`"} =
               ExWebp.Exif.encode(%{gps_longitude: -181.0})

      assert {:error, "Invalid value for EXIF key `gps_altitude`"} =
               ExWebp.Exif.encode(%{gps_altitude: 1.0e10})
    end

    test "corrupt EXIF data never raises" do
      {:ok, tiff} = ExWebp.Exif.encode(@fields)
      assert {:error, "Invalid EXIF data"} = ExWebp.Exif.decode(nil)
      assert {:error, "Invalid EXIF data"} = ExWebp.Exif.decode("II")

      # Truncated and with random bytes overwritten
      for size <- 0..byte_size(tiff), do: assert(decoded?(binary_part(tiff, 0, size)))

      for _ <- 1..500 do
        pos = :rand.uniform(byte_size(tiff)) - 1
        <<head::binary-size(^pos), _, tail::binary>> = tiff
        assert decoded?(head <> <<:rand.uniform(256) - 1>> <> tail)
      end
    end
  end

  defp decoded?(tiff),
    do:
      match?({:ok, %{}}, ExWebp.Exif.decode(tiff)) or
        ExWebp.Exif.decode(tiff) == {:error, "Invalid EXIF data"}

  describe "timing" do
    test "adding exif is fast", %{lossy: lossy, lossless: lossless, bmp: bmp} do
      {:ok, tiff} = ExWebp.Exif.encode(@fields)

      lossy_avg = avg_microseconds(fn -> {:ok, _} = ExWebp.put_exif(lossy, @fields) end)
      lossless_avg = avg_microseconds(fn -> {:ok, _} = ExWebp.put_exif(lossless, @fields) end)
      binary_avg = avg_microseconds(fn -> {:ok, _} = ExWebp.put_exif(lossless, tiff) end)
      encode_avg = avg_microseconds(fn -> {:ok, _} = ExWebp.encode(bmp, quality: 50) end)

      IO.puts("""

      put_exif, average of #{@iterations} runs (#{byte_size(lossy)} B lossy, #{byte_size(lossless)} B lossless):
        lossy, map        #{Float.round(lossy_avg, 1)} µs
        lossless, map     #{Float.round(lossless_avg, 1)} µs
        lossless, binary  #{Float.round(binary_avg, 1)} µs
        encode (compare)  #{Float.round(encode_avg, 1)} µs
      """)

      assert lossy_avg < @max_avg_microseconds
      assert lossless_avg < @max_avg_microseconds
      assert binary_avg < @max_avg_microseconds
    end
  end
end
