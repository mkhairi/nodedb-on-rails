module StoredFilesHelper
  PREVIEW_BYTES = 4096

  # The type is a claim of the uploader. An <img> decodes pixels or shows
  # nothing. An SVG gets no preview, because it can hold scripts.
  IMAGE_TYPES = %w[image/png image/jpeg image/gif image/webp].freeze

  def file_icon(type)
    case type.to_s
    when %r{\Aimage/} then "ti-photo"
    when %r{\Atext/}  then "ti-file-text"
    else "ti-file"
    end
  end

  # The start of a text file, or nil for every other file.
  def text_preview(file, body)
    return unless file.content_type.to_s.start_with?("text/")

    text = body.dup.force_encoding(Encoding::UTF_8)
    text.byteslice(0, PREVIEW_BYTES).scrub("") if text.valid_encoding?
  end
end
