defmodule ExWebp do
  @moduledoc """
  A Fastest WebP image creator for Elixir.
  Originally created by https://github.com/ryochin
  """

  version = Mix.Project.config()[:version]

  use RustlerPrecompiled,
    otp_app: :ex_webp,
    crate: "ex_webp",
    force_build: System.get_env("EXWEBP_COMPILE") in ["1", "true"],
    base_url: "https://github.com/m0rt3nlund/ex_webp/releases/download/nif-v#{version}",
    nif_versions: ["2.15", "2.16"],
    version: version

  @max_dimension 16_383

  @doc """
  Encodes an image (any format the `image` crate reads: PNG, JPEG, BMP...) to WebP.

  Options: `:quality` (0..100, default 50), `:lossless` (boolean), `:width` and `:height`
  (resize to fit, both needed), `:resize_percent`, `:crop` (`%{x:, y:, width:, height:}`) and
  `:exif` (see `put_exif/2`). Never raises: invalid input gives `{:error, reason}`.
  """
  @spec encode(body :: binary(), opts :: Keyword.t()) :: {:ok, binary()} | {:error, String.t()}
  def encode(body, opts \\ [])

  def encode(body, opts) when is_binary(body) and is_list(opts) do
    with :ok <- check_keyword(opts),
         {:ok, width} <- dimension(opts, :width),
         {:ok, height} <- dimension(opts, :height),
         {:ok, resize_percent} <- resize_percent(Keyword.get(opts, :resize_percent, 0)),
         {:ok, quality} <- quality(Keyword.get(opts, :quality, 50)),
         {:ok, crop} <- crop(Keyword.get(opts, :crop)),
         # Before the (slow) encoding, so invalid EXIF fails fast
         {:ok, exif} <- exif(Keyword.get(opts, :exif)),
         {:ok, webp} <-
           call_nif(fn ->
             _encode(body, %{
               width: width,
               height: height,
               resize_percent: resize_percent,
               quality: quality,
               crop: crop,
               lossless: if(Keyword.get(opts, :lossless, false), do: 1, else: 0)
             })
           end) do
      if exif, do: ExWebp.Container.put_exif(webp, exif), else: {:ok, webp}
    end
  end

  def encode(body, _opts) when not is_binary(body), do: {:error, "Image data must be a binary"}
  def encode(_body, _opts), do: {:error, "Options must be a keyword list"}

  @doc """
  Adds EXIF data to an existing WebP image, replacing any EXIF data already in it.

  `exif` is a map of fields, see `ExWebp.Exif`, or an already encoded EXIF (TIFF) binary.
  The image data itself is not touched, only the RIFF container is rewritten.

      {:ok, webp} = ExWebp.put_exif(webp, %{date_time_original: DateTime.utc_now(), make: "Acme"})
  """
  @spec put_exif(webp :: binary(), exif :: ExWebp.Exif.fields() | binary()) ::
          {:ok, binary()} | {:error, String.t()}
  def put_exif(webp, exif) when is_binary(webp) and is_map(exif) do
    with {:ok, exif} <- ExWebp.Exif.encode(exif), do: put_exif(webp, exif)
  end

  def put_exif(webp, exif) when is_binary(webp) and is_binary(exif),
    do: ExWebp.Container.put_exif(webp, exif)

  def put_exif(webp, _exif) when not is_binary(webp), do: {:error, "Invalid WebP data"}
  def put_exif(_webp, _exif), do: {:error, "EXIF must be a map of fields or a binary"}

  @doc "Reads the EXIF data of a WebP image as a map, see `ExWebp.Exif`."
  @spec get_exif(webp :: binary()) :: {:ok, ExWebp.Exif.fields()} | :error | {:error, String.t()}
  def get_exif(webp) do
    with {:ok, exif} <- get_exif_binary(webp), do: ExWebp.Exif.decode(exif)
  end

  @doc "Reads the raw EXIF (TIFF) binary of a WebP image."
  @spec get_exif_binary(webp :: binary()) :: {:ok, binary()} | :error | {:error, String.t()}
  def get_exif_binary(webp), do: ExWebp.Container.get_exif(webp)

  @doc "Decodes a WebP image to raw RGB or RGBA pixels (RGBA when the image has alpha)."
  @spec decode(body :: binary()) :: {:ok, binary()} | {:error, String.t()}
  def decode(body) when is_binary(body), do: call_nif(fn -> _decode(body) end)
  def decode(_body), do: {:error, "Invalid WebP data"}

  # --- Option validation, the NIF raises on values it can't decode ---

  defp check_keyword(opts) do
    if Keyword.keyword?(opts), do: :ok, else: {:error, "Options must be a keyword list"}
  end

  defp dimension(opts, key) do
    case Keyword.get(opts, key, 0) do
      value when is_integer(value) and abs(value) <= @max_dimension -> {:ok, abs(value)}
      _ -> {:error, "Invalid #{key}, must be an integer up to #{@max_dimension}"}
    end
  end

  defp resize_percent(value) when is_number(value) and value >= 0 and value <= 10_000,
    do: {:ok, value / 1}

  defp resize_percent(value) when is_number(value) and value < 0, do: resize_percent(-value)
  defp resize_percent(_), do: {:error, "Invalid resize_percent, must be a number"}

  defp quality(value) when is_number(value) and value >= 0 and value <= 100, do: {:ok, value / 1}
  defp quality(_), do: {:error, "Invalid quality, must be a number from 0 to 100"}

  defp crop(nil), do: {:ok, :undefined}

  defp crop(%{x: x, y: y, width: width, height: height})
       when is_integer(x) and is_integer(y) and is_integer(width) and is_integer(height) and
              abs(x) <= 0xFFFFFFFF and abs(y) <= 0xFFFFFFFF and abs(width) <= 0xFFFFFFFF and
              abs(height) <= 0xFFFFFFFF,
       do: {:ok, %{x: abs(x), y: abs(y), width: abs(width), height: abs(height)}}

  defp crop(_),
    do: {:error, "Invalid crop options, must be a map with integer x, y, width, height"}

  defp exif(nil), do: {:ok, nil}
  defp exif(exif) when is_map(exif), do: ExWebp.Exif.encode(exif)
  defp exif(exif) when is_binary(exif), do: {:ok, exif}
  defp exif(_), do: {:error, "EXIF must be a map of fields or a binary"}

  # A value the NIF can't decode raises ArgumentError, a panic in Rust raises :nif_panicked
  defp call_nif(fun) do
    fun.()
  rescue
    ArgumentError -> {:error, "Invalid options for the NIF"}
    e in ErlangError -> {:error, "NIF failed: #{inspect(e.original)}"}
  end

  # NIF function definition
  @spec _encode(body :: binary, config :: map) :: {:ok, binary} | {:error, String.t()}
  defp _encode(_body, _config), do: :erlang.nif_error(:nif_not_loaded)

  @spec _decode(body :: binary) :: {:ok, binary} | {:error, String.t()}
  defp _decode(_body), do: :erlang.nif_error(:nif_not_loaded)
end
