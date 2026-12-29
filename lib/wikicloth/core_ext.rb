require 'nokogiri'

READ_MODE = "r:UTF-8"

module ExtendedString

  def blank?
    respond_to?(:empty?) ? empty? : !self
  end

  def addslashes
    self.gsub(/['"\\\x0]/,'\\\\\0');
  end

  def to_slug
    self.gsub(/\W+/, '-').gsub(/^-+/,'').gsub(/-+$/,'').downcase
  end

  # percent-encode everything except RFC 2396 unreserved characters
  # (replaces URI.escape, which was removed in ruby 3.0)
  def uri_escape
    self.gsub(/[^\-_.!~*'()a-zA-Z\d]/) { |c| c.bytes.map { |b| "%%%02X" % b }.join }
  end

  AUTO_LINK_URL = /\bhttps?:\/\/[^\s<>"]+/i

  # link the http(s) urls found in the text of an html fragment
  def auto_link
    doc = Nokogiri::HTML::DocumentFragment.parse(to_s)
    doc.xpath(".//text()").each do |node|
      next unless node.text =~ AUTO_LINK_URL
      # skip text already inside a link, links can not be nested
      next if node.ancestors.any? { |parent| parent.name == "a" }
      rest = node.text
      while rest =~ AUTO_LINK_URL
        before, url, rest = $`, $&, $'
        # punctuation at the end belongs to the sentence, not the url
        size = url.size
        unbalanced = url.count(")") - url.count("(")
        while (closing = url[size - 1] == ")") ? unbalanced > 0 : ".,;:!?']".include?(url[size - 1])
          unbalanced -= 1 if closing
          size -= 1
        end
        rest = url[size..-1] + rest
        url = url[0, size]
        node.add_previous_sibling(Nokogiri::XML::Text.new(before, doc.document)) unless before.empty?
        if url =~ /\Ahttps?:\/\/[^\/]/i
          link = Nokogiri::XML::Node.new("a", doc.document)
          link["href"] = url
          link.content = url
          node.add_previous_sibling(link)
        else
          node.add_previous_sibling(Nokogiri::XML::Text.new(url, doc.document))
        end
      end
      rest.empty? ? node.remove : node.content = rest
    end
    doc.to_s
  end

  def last(n)
    self[-n,n]
  end

  def dump()
    ret = to_s
    delete!(to_s)
    ret
  end

  def smart_split(char)
    ret = []
    tmp = ""
    inside = 0
    to_s.each_char do |x|
      if x == char && inside == 0
        ret << tmp
        tmp = ""
      else
        inside += 1 if x == "[" || x == "{" || x == "<"
        inside -= 1 if x == "]" || x == "}" || x == ">"
        tmp += x
      end
    end
    ret << tmp unless tmp.empty?
    ret
  end

end
