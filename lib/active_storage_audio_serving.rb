# Serves audio blobs without Active Storage's chunked, length-less streaming
# path and without answering the browser's initial media request with a 206.
#
# A media element normally opens with `Range: bytes=0-`, which means "the whole
# file". Active Storage sees a Range header and replies with 206 Partial
# Content. Browsers do not put such a response in their HTTP cache as a complete
# resource, so every page load downloaded the whole track again. Treating a
# whole-file range as a normal 200 response gives the browser a cacheable,
# Content-Length-bearing response that it can replay instantly.
#
# Real partial ranges (seeking) are also served from disk here. Active Storage
# rejects a single range larger than `streaming_chunk_max_size` (100 MB by
# default) with 416 Range Not Satisfiable, which a long track can easily exceed
# when the browser seeks with an open-ended `bytes=N-`. Reading a bounded slice
# ourselves avoids both that limit and its in-memory `download_chunk`.
#
# The regular Active Storage streaming path uses ActionController::Live, which
# deliberately removes Content-Length and switches to chunked encoding. For
# local disk files we can stream the file directly instead: no live thread, a
# proper length and the same cache validators as any other static file.
module ActiveStorageAudioServing
  # Long tracks can be hundreds of megabytes. Cap each seek response so a
  # single `bytes=N-` ("everything from N") never materialises the rest of the
  # file in memory; the browser asks for the following slice as it plays.
  MAX_RANGE_BYTES = 8.megabytes

  def send_blob_stream(blob, disposition: nil)
    path = audio_disk_path(blob)
    return super unless path

    send_audio_file(blob, path)
  end

  def send_blob_byte_range_data(blob, range_header, disposition: nil)
    path = audio_disk_path(blob)
    return super unless path

    ranges = Rack::Utils.get_byte_ranges(range_header, blob.byte_size)
    return super unless ranges&.length == 1

    range = ranges.first
    return super unless range

    if range.begin.zero? && range.end == blob.byte_size - 1
      send_audio_file(blob, path)
    else
      send_audio_range(blob, path, range)
    end
  end

  private

  def audio_disk_path(blob)
    return unless blob.respond_to?(:audio?) && blob.audio?

    service = blob.service
    return unless service.respond_to?(:path_for)

    path = service.path_for(blob.key)
    path if File.file?(path)
  rescue StandardError
    nil
  end

  def send_audio_file(blob, path)
    response.headers['Accept-Ranges'] = 'bytes'
    response.headers['Content-Length'] = blob.byte_size.to_s

    send_file path,
              filename: blob.filename.sanitized,
              type: blob.content_type_for_serving,
              disposition: :inline
  end

  def send_audio_range(blob, path, range)
    finish = [range.end, range.begin + MAX_RANGE_BYTES - 1].min
    length = finish - range.begin + 1

    data = File.open(path, 'rb') do |file|
      file.seek(range.begin)
      file.read(length)
    end

    response.headers['Accept-Ranges'] = 'bytes'
    response.headers['Content-Range'] = "bytes #{range.begin}-#{finish}/#{blob.byte_size}"
    response.headers['Content-Length'] = data.bytesize.to_s

    send_data data,
              filename: blob.filename.sanitized,
              type: blob.content_type_for_serving,
              disposition: :inline,
              status: :partial_content
  end
end
