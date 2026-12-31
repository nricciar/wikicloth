module WikiCloth

class WikiBuffer::Link < WikiBuffer

  def initialize(data="",options={})
    super(data,options)
    @in_quotes = false
    @checktrailing = false
  end

  def internal_link
    @internal_link ||= false
  end

  def stays_open?(text)
    !@checktrailing && !text.include?("]")
  end

  def to_html
    return "" if @unclosed
    link_handler = @options[:link_handler]
    unless self.internal_link || params[0].strip !~ /^\s*((([a-z]+):\/\/|mailto:)|[\?\/])(.*)/
      protocol, address = $1, $4
      # handlers put the url in an attribute
      url = params[0].strip.gsub(/["<>]/) { |c| c.uri_escape }
      if !Sanitizer.safe_url?(url, @options)
        # not a link, leave it as text
        return "[#{Sanitizer.escape(params[0])}#{" #{params.last}" if params.length > 1}]"
      elsif protocol.downcase == "mailto:"
        return link_handler.external_link(url, address)
      elsif params.length > 1
        return link_handler.external_link(url, params.last.strip)
      else
        return link_handler.external_link(url)
      end
    else
      case
      when !self.internal_link
        return "[#{params[0]}]"        
      when params[0] =~ /^:(.*)/
        return link_handler.link_for(params[0],params[1])
      when params[0] =~ /^\s*([^\]\s:]+)\s*:(.*)$/
        return link_handler.link_for_resource($1,$2,params[1..-1])
      else
        return "" if params[0].blank? && params[1].blank?
        return link_handler.link_for(params[0],params[1])
      end
    end
  end

  # The document ended before the link did. If it is only waiting to see if
  # there are trailing letters it is fine, otherwise it is just text.
  def eof()
    if @checktrailing
      self.current_param = self.data
      self.data = ""
    else
      @unclosed = true
      bracket = self.internal_link ? "&#91;&#91;" : "&#91;"
      self.data = bracket + (params[0..-2] + [self.data]).join(self.internal_link ? "|" : " ").gsub("[", "&#91;")
    end
  end

  protected
  def internal_link=(val)
    @internal_link = (val == true ? true : false)
  end

  def new_char()
    case
    when @checktrailing && current_char !~ /\w/
      self.current_param = self.data
      self.data = current_char == '{' ? "" : current_char
      return false

    # check if this link is internal or external
    when previous_char.blank? && current_char == '['
      self.internal_link = true

    # Marks the beginning of another paramater for
    # the current object
    when current_char == '|' && self.internal_link == true && @in_quotes == false
      self.current_param = self.data
      self.data = ""
      self.params << ""

    # URL label
    when current_char == ' ' && self.internal_link == false && params[1].nil? && !self.data.blank?
      self.current_param = self.data
      self.data = ""
      self.params << ""

    # end of link
    when current_char == ']' && ((previous_char == ']' && self.internal_link == true) || self.internal_link == false)  && @in_quotes == false
      self.current_param = self.data
      if self.internal_link == true
        self.data.chop!.rstrip!
        self.params << "" unless self.params.size > 1
        @checktrailing = true
      else
        self.data = ""
        return false
      end
    else
      self.data += current_char unless current_char == ' ' && self.data.blank?
    end

    return true
  end

end

end
