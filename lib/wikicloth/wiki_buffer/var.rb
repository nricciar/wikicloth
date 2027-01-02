require 'expression_parser'
require 'digest/sha2'
require 'cgi'

module WikiCloth

class WikiBuffer::Var < WikiBuffer

  def initialize(data="",options={})
    super(data,options)
    self.buffer_type = "var"
    @in_quotes = false
    @tag_start = true
    @tag_size = 2
    @close_size = 2
    @fname = nil
  end

  def tag_size
    @tag_size
  end

  def tag_size=(val)
    @tag_size = val
  end

  def skip_links?
    false
  end

  def skip_html?
    false
  end

  def tag_start
    @tag_start
  end

  def tag_start=(val)
    @tag_start = val
  end

  def function_name
    @fname.nil? ? nil : @fname.strip
  end

  def to_html
    return "" if will_not_be_rendered || expansion_limit_reached?

    ret = expand.to_s
    # every expansion counts for something, or empty ones would be free
    @options[:expansion_size] = @options[:expansion_size].to_i + ret.bytesize + self.data.to_s.bytesize + 32
    if expansion_limit_reached?
      # reported at the end of the page, this could be anywhere
      @options[:expansion_limit_reached] = true
      self.data = ""
      return ""
    end
    ret
  end

  def will_not_be_rendered
    @options[:buffer].buffers.reverse.each do |buffer|
      if buffer.instance_of?(WikiBuffer::Var) && buffer.is_function?
        return true if buffer.function_name == "#if" && buffer.params.size == 2 && param_text(buffer.params[0]).strip.blank?
        return true if buffer.function_name == "#if" && buffer.params.size == 3 && !param_text(buffer.params[0]).strip.blank?
      end
    end
    false
  end

  def default_functions(name,params)
    case name
    when "#if"
      params.first.blank? ? params[2] : params[1]
    when "#switch"
      match = params.first
      default = nil
      for p in params[1..-1]
        temp = p.split("=")
        if p !~ /=/ && temp.length == 1 && p == params.last
          return p
        elsif temp.instance_of?(Array) && temp.length > 0
          test = temp.first.strip
          default = temp[1..-1].join("=").strip if test == "#default"
          return temp[1..-1].join("=").strip if test == match || (test == "none" && match.blank?)
        end
      end
      default.nil? ? "" : default
    when "#expr"
      begin
        evaluate(params.first)
      rescue RuntimeError => err
        expression_error(err)
      end
    when "#ifexpr"
      val = false
      begin
        # comparisons result in 1 or 0, and 0 is true in ruby
        val = evaluate(params.first) != 0
      rescue RuntimeError
      end
      if val
        params[1]
      else
        params[2]
      end
    when "#ifeq"
      if params[0] =~ /^[0-9A-Fa-f]+$/ && params[1] =~ /^[0-9A-Fa-f]+$/
        params[0].to_i == params[1].to_i ? params[2] : params[3]
      else
        params[0] == params[1] ? params[2] : params[3]
      end
    when "#len"
      params.first.length
    when "#sub"
      # without tags, cutting one in half would leave broken html
      params.first.gsub(/<[^<>]*>/,'')[params[1].to_i,params[2].to_i]
    when "#pad"
      pad(params[0], params[1], params[2], params[3])
    when "#iferror"
      params.first =~ /error/ ? params[1] : params[2]
    when "#capture"
      @options[:params][params.first] = params[1]
      ""
    when "urlencode"
      params.first.uri_escape
    when "lc"
      params.first.downcase
    when "uc"
      params.first.upcase
    when "ucfirst"
      params.first.capitalize
    when "lcfirst"
      params.first[0,1].downcase + params.first[1..-1].to_s
    when "anchorencode"
      params.first.gsub(/\s+/,'_')
    when "plural"
      begin
        expr_value = evaluate(params.first)
        expr_value.finite? && expr_value.to_i == 1 ? params[1] : params[2]
      rescue RuntimeError => err
        expression_error(err)
      end
    when "ns"
      values = {
        "" => "", "0" => "",
        "1" => localise_ns("Talk"), "talk" => localise_ns("Talk"),
        "6" => localise_ns("File"), "file" => localise_ns("File"), "image" => localise_ns("File"),
        "10" => localise_ns("Template"), "template" => localise_ns("Template"),
        "14" => localise_ns("Category"), "category" => localise_ns("Category"),
        "-1" => localise_ns("Special"), "special" => localise_ns("Special"),
        "12" => localise_ns("Help"), "help" => localise_ns("Help"),
        "-2" => localise_ns("Media"), "media" => localise_ns("Media") }

      values[localise_ns(params.first,:en).gsub(/\s+/,'_').downcase]
    when "#language"
      WikiNamespaces.language_name(params.first)
    when "#tag"
      build_tag(params)
    when "debug"
      ret = nil
      case params.first
      when "param"
        Sanitizer.escape(template_param(params[1].to_s))
      when "buffer"
        ret = "<pre>"
        buffer = @options[:buffer].buffers
        buffer.each do |b|
          ret += " --- #{b.class}"
          ret += b.instance_of?(WikiBuffer::HTMLElement) ? " -- #{Sanitizer.escape(b.element_name)}\n" : " -- #{Sanitizer.escape(b.data)}\n"
        end
        "#{ret}</pre>"
      end
    end
  end

  def localise_ns(name,lang=nil)
    WikiNamespaces.localise_ns(name,lang)
  end

  def is_param?
    @tag_size == 3 ? true : false
  end

  def is_function?
    self.function_name.nil? || self.function_name.blank? ? false : true
  end

  protected
  # characters that mean something inside the attributes of a template tag
  TEMPLATE_ATTRIBUTE_CHARS = /[&<>"'\[\]{}|=]/

  def expansion_limit_reached?
    @options[:expansion_size].to_i > (@options[:max_expansion_size] || MAX_EXPANSION_SIZE)
  end

  def expand
    if self.is_function?
      args = params.collect { |p| param_text(p).strip }
      if Extension.function_exists?(function_name)
        return Extension.functions[function_name][:klass].new(@options).instance_exec( args, &Extension.functions[function_name][:block] )
      end
      ret = default_functions(function_name,args)
      ret.nil? ? @options[:link_handler].function(function_name, args) : ret
    elsif self.is_param?
      template_param(param_text(params[0])) || param_text(params[1])
    else
      expand_template
    end
  end

  def expand_template
    key = param_text(params[0]).strip
    if template_stack.include?(key)
      debug_tree = Sanitizer.escape(@options[:buffer].buffers.collect { |b| b.debug }.join("-->"))
      return "<span class=\"error\">#{I18n.t('template loop detected', :tree => debug_tree)}</span>"
    end

    key_options = params[1..-1].collect { |p| p.is_a?(Hash) ? { :name => p[:name].strip, :value => p[:value].strip } : p.strip }
    key_digest = Digest::SHA256.hexdigest(key_options.sort {|x,y| (x.is_a?(Hash) ? x[:name] : x) <=> (y.is_a?(Hash) ? y[:name] : y) }.inspect)

    return Sanitizer.utf8(@options[:params][key]) if @options[:params].has_key?(key)
    # if we have a valid cache fragment use it
    return @options[:cache][key][key_digest] unless @options[:cache].nil? || @options[:cache][key].nil? || @options[:cache][key][key_digest].nil?

    ret = Sanitizer.utf8(@options[:link_handler].include_resource(key,key_options)).gsub(/<!--.*?-->/m,"")
    count = 0
    tag_attr = key_options.collect { |p|
      name, value = p.is_a?(Hash) ? [encode_name(p[:name].gsub(/["'<>\/=]/,'')), p[:value]] : [count += 1, p]
      "#{name}=\"#{encode_attribute(value)}\""
    }.join(" ")

    # put template at beginning of buffer
    self.data = "<template __token=\"#{@options[:template_token]}\" __name=\"#{encode_attribute(key)}\" __hash=\"#{key_digest}\" #{tag_attr}>#{ret}</template>" unless ret.blank?
    ""
  end

  def encode_attribute(value)
    value.gsub(TEMPLATE_ATTRIBUTE_CHARS) { |c| "&##{c.ord};" }
  end

  # a space would end the name of an attribute
  def encode_name(name)
    name.gsub(' ', '&#32;')
  end

  # names of the templates we are in, outermost first
  def template_stack
    @options[:buffer].buffers.collect { |b|
      CGI.unescapeHTML(b.get_param("__name").to_s) if b.instance_of?(WikiBuffer::HTMLElement) && b.element_name == "template"
    }.compact
  end

  # value of a parameter given to the innermost template that has it
  def template_param(name)
    # knowing the token would allow a page to pose as a template
    return nil if name.strip == "__token"
    @options[:buffer].buffers.reverse.each do |b|
      next unless b.instance_of?(WikiBuffer::HTMLElement) && b.element_name == "template"
      ret = b.get_param(encode_name(name.strip))
      return CGI.unescapeHTML(ret) unless ret.nil?
    end
    nil
  end

  def param_text(param)
    param.is_a?(Hash) ? "#{param[:name]}=#{param[:value]}" : param.to_s
  end

  # Only ever fails with a RuntimeError
  def evaluate(expression)
    # a < in the page is escaped at this point
    ExpressionParser::Parser.new.parse(CGI.unescapeHTML(expression).dup)
  rescue ZeroDivisionError, SystemStackError => err
    raise RuntimeError, err.message
  end

  def expression_error(err)
    I18n.t('expression error', :error => Sanitizer.escape(err.message))
  end

  def pad(text, width, padding, side)
    width = [width.to_i, @options[:max_pad_length] || MAX_PAD_LENGTH].min
    padding = padding.to_s.delete("<")
    return text if padding.empty?
    case side
    when "right" then text.ljust(width, padding)
    when "center" then text.center(width, padding)
    else text.rjust(width, padding)
    end
  end

  def build_tag(params)
    name = params.first.to_s.downcase
    return "" if name.empty?
    content = params.length > 1 ? params.last : ""
    return Sanitizer.escape(content) if name == "nowiki"

    tag_attrs = {}
    (params[1..-2] || []).each do |attr|
      tag_attrs[$1.downcase] = $2 if attr =~ /\A\s*(\w+)\s*=\s*"(.*)"\s*\z/m
    end
    attributes = Sanitizer.wiki_attributes(tag_attrs.collect { |k,v| "#{k}=\"#{v.gsub('"','&quot;')}\"" }.join(" "))
    return Sanitizer.escape("<#{name}#{attributes}>#{content}</#{name}>") unless WikiBuffer::HTMLElement::ALLOWED_ELEMENTS.include?(name)
    "<#{name}#{attributes}>#{content}</#{name}>"
  end

  def function_name=(val)
    @fname = val
  end

  def new_char()
    case
    when current_char == '|' && @in_quotes == false
      self.current_param = self.data
      self.data = ""
      self.params << ""

    # Start of either a function or a namespace change
    when current_char == ':' && @in_quotes == false && self.params.size <= 1
      if self.data.blank? || self.data.include?(":")
	self.data << current_char
      else
        self.function_name = self.data
        self.data = ""
      end

    # Dealing with variable names within functions
    # and variables
    when current_char == '=' && @in_quotes == false && !is_function?
      self.current_param = self.data
      self.data = ""
      self.name_current_param()

    # End of a template, variable, or function
    when current_char == '}' && previous_char == '}'
      if @close_size == @tag_size
        self.data.chop!
        self.current_param = self.data
        self.data = ""
        return false
      else
        @close_size += 1
      end

    else
      self.data << current_char
      if @tag_start
        # FIXME: template params and templates colliding
        if @tag_size > 3
          if @tag_size == 5
            @options[:buffer].buffers << WikiBuffer::Var.new(self.data,@options)
            @options[:buffer].buffers[-1].tag_start = false
            self.data = ""
            @tag_size = 3
            return true
          end
        end
        @tag_start = false
      end
    end

    return true
  end

end

end
