module PostsHelper
  # The text with each word of the query marked. Both stay escaped.
  def mark_terms(text, query)
    words = query.to_s.scan(/[[:alnum:]]+/)
    return text if words.empty?

    parts = text.split(/\b(#{Regexp.union(words).source})\b/i)
    safe_join(parts.each_with_index.map { |part, i| i.odd? ? tag.mark(part, class: "rounded-xs bg-amber-200 text-inherit dark:bg-amber-500/35") : part })
  end

  def post_score(post) = "#{@fuzzy ? "fuzzy" : "bm25"} #{format("%.3f", post.search_score.to_f)}"
end
