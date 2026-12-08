# Serves audio blobs without Active Storage's chunked, length-less streaming
# path and without answering the browser's initial media request with a 206.
#
# A media element normally opens with `Range: bytes=0-`, which means "the whole
# file". Active Storage sees a Range header and replies with 206 Partial
# Content. Browsers do not put such a response in their HTTP cache as a complete
# resource, so every page load downloaded the whole track again. Treating a
# whole-file range as a normal 200 response gives the browser a cacheable,
# Content-Length-bearing response that it can replay instantly; real partial
# ranges (seeking) still go through Active Storage's range handling.
#
# The regular Active Storage streaming path uses ActionController::Live, which
# deliberately removes Content-Length and switches to chunked encoding. For
# local disk files we can stream the file directly instead: no live thread, a
# proper length and the same cache validators as any other static file.
module ActiveStorageAudioServing
  def send_blob_stream(blob, disposition: nil)
    path = audio_disk_path(blob)
    return super unless path

    send_audio_file(blob, path)
  end

  def send_blob_byte_range_data(blob, range_header, disposition: nil)
    path = audio_disk_path(blob)
    return super unless path
    return super unless whole_blob_range?(blob, range_header)

    send_audio_file(blob, path)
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

  def whole_blob_range?(blob, range_header)
    ranges = Rack::Utils.get_byte_ranges(range_header, blob.byte_size)
    return false unless ranges&.length == 1 && ranges.first

    range = ranges.first
    range.begin.zero? && range.end == blob.byte_size - 1
  end

  def send_audio_file(blob, path)
    response.headers['Accept-Ranges'] = 'bytes'
    response.headers['Content-Length'] = blob.byte_size.to_s

    send_file path,
              filename: blob.filename.sanitized,
              type: blob.content_type_for_serving,
              disposition: :inline
  end
end
