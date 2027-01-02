module WikiCloth
class WikiBuffer

  HEADING = /^(={1,6})(.*?)\1/
  # tags that bold, italic and links in a heading are rendered as
  HEADING_MARKUP = /<\/?[abi](?:\s[^<>]*)?>/i

  # limits to keep a page from using up all cpu time and memory, each can be
  # changed with an option of the same name in lower case
  MAX_NESTING = 100
  MAX_PAD_LENGTH = 500
  MAX_EXPANSION_SIZE = 2 * 1024 * 1024

  # Text after an unclosed tag, link, table, ... is parsed again at the end of
  # the document. More characters than this, or a few times the size of the
  # document, only happens if it is made to be slow.
  REPARSE_LIMIT = 200_000

  def initialize(data="",options={})
    @options = options
    @options[:buffer] ||= self
    self.data = data
    self.buffer_type = nil
    @section_count = 0
    @buffers ||= [ ]
    @buffers << self
    @list_data = []
    @check_new_tag = false
    @indent = nil
    @previous_line_empty = false
    @paragraph_open = false
  end

  def debug
    name = self.params[0]
    name = name[:name] if name.is_a?(Hash)
    name.blank? ? self.class.to_s : name
  end

  def run_globals?
    true
  end

  def buffers
    @buffers
  end

  def skip_html?
    false
  end

  def skip_links?
    false
  end

  # Used at the end of the document: true if this buffer collects text and
  # there is nothing in the text given that would end it
  def stays_open?(text)
    false
  end

  def data
    @data ||= +""
  end

  def params
    @params ||= [ "" ]
  end

  def get_param(name,default=nil)
    ret = nil
    self.params.each do |param|
      ret = param[:value] if param.instance_of?(Hash) && param[:name] == name
    end
    ret.nil? ? default : ret
  end

  def in_template?
    @options[:buffer].buffers.each do |b|
      return true if b.instance_of?(WikiBuffer::HTMLElement) && b.element_name == "template"
    end
    false
  end

  def buffer_type
    @buffer_type
  end

  def to_html
    self.params.join("\n") + (@list_data.empty? ? "" : render_list_data()) + (@paragraph_open ? "</p>" : "")
  end

  def check_globals()
    return false if self.class != WikiBuffer

    if previous_char == "\n" || previous_char == ""
      if @indent == @buffers[-1].object_id && current_char != " "
        @indent = nil
        # close pre tag
        cc_temp = current_char
        "</pre>\n".each_char { |c| self.add_char(c) }
        # get the parser back on the right track
        "\n#{cc_temp}".each_char { |c| @buffers[-1].add_char(c) }
        return true
      elsif @indent == @buffers[-1].object_id && current_char == " "
        return true
      end
      if current_char == " " && @indent.nil? && ![WikiBuffer::HTMLElement,WikiBuffer::Var].include?(@buffers[-1].class)
        "\n<pre>".each_char { |c| @buffers[-1].add_char(c) }
        @indent = @buffers[-1].object_id
        return true
      end
    end

    if @buffers[-1].run_globals?
      # new html tag
      if @check_new_tag == true && current_char =~ /[a-z]/i && !@buffers[-1].skip_html?
        @buffers[-1].data.chop!
        if nesting_limit_reached?
          @buffers[-1].data << "&lt;"
        else
          parent = @buffers[-1].element_name if @buffers[-1].class == WikiBuffer::HTMLElement
          @buffers << WikiBuffer::HTMLElement.new("",@options,parent)
        end
      end
      @check_new_tag = current_char == '<' ? true : false

      if nesting_limit_reached?
        # escaped, or it would be tried again later
        return false unless current_char == "[" || current_char == "{"
        @buffers[-1].data << (current_char == "[" ? "&#91;" : "&#123;")
        return true
      end

      # global
      case
      # start variable
      when previous_char == '{' && current_char == '{'
        if @buffers[-1].instance_of?(WikiBuffer::Var) && @buffers[-1].tag_start == true
          @buffers[-1].tag_size += 1
        else
          @buffers[-1].data.chop! if @buffers[-1].data[-1,1] == '{'
          @buffers << WikiBuffer::Var.new("",@options)
        end
        return true

      # start link
      when current_char == '[' && previous_char != '[' && !@buffers[-1].skip_links?
        @buffers << WikiBuffer::Link.new("",@options)
        return true

      # start table
      when previous_char == '{' && current_char == "|"
        @buffers[-1].data.chop!
        @buffers << WikiBuffer::Table.new("",@options)
        return true

      end
    end

    return false
  end

  def add_word(w)
    self.previous_char = w[-2,1]
    self.current_char = w[-1,1]
    @buffers[-1].data += w
  end

  def eof()
    return if @buffers.size == 1

    if self.class == WikiBuffer
      reparse = [REPARSE_LIMIT, @options[:document_size].to_i * 5].max
      while @buffers.size > 1
        @buffers[-1].eof()
        tmp = @buffers.pop
        append_rendered(tmp)
        next if tmp.data.blank?
        if @buffers[-1].stays_open?(tmp.data)
          # The parent is not closed either and all markup in here has been
          # parsed. Going through it again for every level would take forever.
          @buffers[-1].data += tmp.data
        elsif (reparse -= tmp.data.size) < 0
          if @buffers.size > 1
            @buffers[-1].data += tmp.data
          else
            # nothing in it can start something new
            tmp.data.gsub(/[<\[{]/, '<' => '&lt;', '[' => '&#91;', '{' => '&#123;').each_char { |x| self.add_char(x) }
          end
        else
          tmp.data.each_char { |x| self.add_char(x) }
        end
      end
    else
      # default cleanup tasks
    end
  end

  def add_char(c)
    self.previous_char = self.current_char
    self.current_char = c

    if self.check_globals() == false
      case
      when @buffers.size == 1
        return self.new_char()
      when @buffers[-1].add_char(c) == false && self.class == WikiBuffer
        tmp = @buffers.pop
        append_rendered(tmp)
        # any data left in the buffer we feed into the parent
        unless tmp.data.nil?
          tmp.data.each_char { |x| self.add_char(x) }
        end
      end
    end
  end

  protected
  def nesting_limit_reached?
    @buffers.size > (@options[:max_nesting] || MAX_NESTING)
  end

  # add the output of a finished buffer to its parent
  def append_rendered(buffer)
    rendered = buffer.send("to_#{@options[:output]}").sub(/<\z/,"&lt;")
    # a stray < must not turn what comes after it into a tag
    @buffers[-1].data = @buffers[-1].data.chop + "&lt;" if @buffers[-1].data.end_with?("<")
    @buffers[-1].data += rendered
  end

  # only executed in the default state
  def new_char()
    case
    when current_char == "\n"
      # Anything that is not a tag by now is just text. Has to be done before
      # markup next to it is removed or replaced.
      self.data.gsub!(/<(?![a-z\/]|!--)/i,"&lt;")

      # Underline, and Strikethrough
      if @options[:extended_markup] == true
        self.data.gsub!(/---([^-]+)---/,"<strike>\\1</strike>")
        self.data.gsub!(/_([^_]+)_/,"<u>\\1</u>")
      end

      # Behavior Switches
      self.data.gsub!(/__([\w]+)__/) { |r|
        case behavior_switch_key_name($1)
        when "behavior_switches.toc"
          @options[:link_handler].toc(@options[:sections], @options[:toc_numbered])
        when "behavior_switches.noeditsection"
          @options[:noedit] = true
        when "behavior_switches.editsection"
          @options[:noedit] = false
        else
          ""
        end
      }

      # Horizontal Rule
      self.data.gsub!(/^([-]{4,})/) { |r| "<hr />" }

      render_bold_italic()

      # Lists
      tmp = +''
      self.data.each_line do |line|
        if line =~ /^([#\*:;]+)/
          # Add current line to list data
          @list_data << line
        else
          # render list if list data was just closed
          tmp += render_list_data() unless @list_data.empty?
          tmp += line
        end
      end
      self.data = tmp

      # Headings
      is_heading = false
      self.data.gsub!(HEADING) { |r|
        is_heading = true
        (@paragraph_open ? "</p>" : "") + gen_heading($1.length,$2.strip)
      }

      self.data = self.data.auto_link

      # Paragraphs
      if is_heading
        @paragraph_open = false
      else
        if self.data =~ /^\s*$/ && @paragraph_open && @list_data.empty?
          self.data = "</p>#{self.data}"
          @paragraph_open = false
        else
          if self.data !~ /^\s*$/
            self.data = "<p>#{self.data}" and @paragraph_open = true unless @paragraph_open
          end
        end
      end

      self.params << self.data
      self.data = ""
    else
      self.data << current_char
    end
    return true
  end

  def behavior_switch_key_name(name)
    keys = [:toc,:notoc,:forcetoc,:noeditsection,:editsection]
    locales = [@options[:locale],I18n.default_locale,:en].uniq
    values = {}

    locales.each do |locale|
      I18n.with_locale(locale) do
        keys.each do |key|
          values[I18n.t("behavior_switches.#{key.to_s}")] = "behavior_switches.#{key.to_s}"
        end
      end
    end

    values[name]
  end

  def gen_heading(hnum,title)
    id = get_id_for(title.gsub(HEADING_MARKUP,'').gsub(/\s+/,'_'))
    "<h#{hnum}>" + (@options[:noedit] == true ? "" :
      "<span class=\"editsection\">&#91;<a href=\"" + @options[:link_handler].section_link(id) +
      "\" title=\"#{I18n.t('edit section', :name => Sanitizer.text_only(title))}\">#{I18n.t('edit')}</a>&#93;</span> ") +
      "<a name=\"#{id}\"></a><span class=\"mw-headline\" id=\"#{id}\">#{title}</span></h#{hnum}>\n"
  end

  def get_id_for(val)
    val.gsub!(/[^A-Za-z0-9_[:^ascii:]]+/,'')
    @idmap ||= {}
    @idmap[val] ||= 0
    @idmap[val] += 1
    @idmap[val] == 1 ? val : "#{val}-#{@idmap[val]}"
  end

  def name_current_param()
    params[-1] = { :value => "", :name => params[-1] } unless params[-1].kind_of?(Hash) || params[-1].nil?
  end

  def current_param=(val)
    unless self.params[-1].nil? || self.params[-1].kind_of?(String)
      self.params[-1][:value] = val
    else
      self.params[-1] = val
    end
  end

  def params=(val)
    @params = val
  end

  def buffer_type=(val)
    @buffer_type = val
  end

  def data=(val)
    # literals can not be modified, data is
    @data = val.nil? ? nil : +val
  end

  def current_char=(val)
    @current_char = val
  end

  def current_char
    @current_char ||= ""
  end

  def previous_char=(val)
    @previous_char = val
  end

  def previous_char
    @previous_char
  end

  def current_line=(val)
    @current_line = val
  end

  def current_line
    @current_line ||= ""
  end

  BOLD_ITALIC_MAP = {
        0 => {
          :bold        => [10, "<b>"],
          :italic      => [20, "<i>"],
          :bold_italic => [40, "<i><b>"],
          :four        => [10, "'<b>"],
          :finish      => [0, ""]
        },
        10 => {
          :bold        => [0, "</b>"],
          :italic      => [30, "<i>"],
          :bold_italic => [20, "</b><i>"],
          :four        => [0, "'</b>"],
          :finish      => [0, "</b>"]
        },
        20 => {
          :bold        => [40, "<b>"],
          :italic      => [0, "</i>"],
          :bold_italic => [10, "</i><b>"],
          :four        => [40, "'<b>"],
          :finish      => [0, "</i>"]
        },
        30 => {
          :bold        => [20, "</i></b><i>"],
          :italic      => [10, "</i>"],
          :bold_italic => [0, "</i></b>"],
          :four        => [20, "'</i></b><i>"],
          :finish      => [0, "</i></b>"]
        },
        40 => {
          :bold        => [20, "</b>"],
          :italic      => [10, "</b></i><b>"],
          :bold_italic => [0, "</b></i>"],
          :four        => [20, "'</b>"],
          :finish      => [0, "</b></i>"]
          },
      }

  def render_bold_italic()

    commands = []
    self.data.scan(/([\']{2,5})/) do
        commands << {
          :len => $1.length,
          :type => [nil, nil, :italic, :bold, :four, :bold_italic][$1.length],
          :pos => $~.offset(0).first
        }
      end
    commands << {:type => :finish}

    state = 0
    commands.each do |c|
        trans = BOLD_ITALIC_MAP[state][c[:type]]
        c[:output] = trans.last
        state = trans.first
      end

    index = 0
    self.data.gsub!(/([\']{2,5})/) do
        output = commands[index][:output]
        index += 1
        output
      end
    self.data << commands.last[:output]
  end

  def render_list_data()

    ret = +""
    last = ""

    process_line = Proc.new do |pieces, content|

        common = 0
        (0..last.length - 1).each do |i|
          if list_tag_for(last[i]) == list_tag_for(pieces[i])
            common += 1
          else
            break
          end
        end

        close = last[common..-1].reverse
        open = pieces[common..-1]

        close.each_char do |e|
          ret << "</#{list_inner_tag_for(e)}></#{list_tag_for(e)}>"
        end
        if open == '' && pieces != ''
          if last != ''
            ret << "</#{list_inner_tag_for(last[-1,1])}>"
          end
          ret << "<#{list_inner_tag_for(pieces[-1,1])}>"
        end
        open.each_char do |e|
          ret << "<#{list_tag_for(e)}><#{list_inner_tag_for(e)}>"
        end
        
        ret << content

        last = pieces.clone
      end

    (@list_data + ['']).each do |l|
      if l =~ /^([#\*:;]+)\s*(.*)$/
        pieces = $1
        content = $2
        colon = pieces[-1,1] == ';' ? definition_list_colon_index(content) : nil
        if colon
          process_line.call(pieces, content[0...colon].strip)
          process_line.call(pieces[0..-2] + ':', content[(colon + 1)..-1].strip)
        else
          process_line.call(pieces, content)
        end
      end
    end
    process_line.call('', '')

    @list_data = []
    ret + "\n"
  end

  # First colon that splits "; term : definition". Links and templates are
  # already HTML here, and bare URLs are not autolinked yet. A plain "<",
  # "</" plus a non-letter, a void tag, or an unmatched opener is text.
  DEFINITION_LIST_TAG = /\G<\/?[A-Za-z](?:[^>"'<]|"[^"]*"|'[^']*')*>/
  DEFINITION_LIST_URL = /\G(?:[A-Za-z][A-Za-z0-9+.-]*:\/\/|mailto:(?=\S))[^\s<]+/i
  DEFINITION_LIST_VOID = /\A(?:area|base|br|col|embed|hr|img|input|link|meta|param|source|track|wbr)\z/i

  def definition_list_colon_index(text)
    i = 0
    missing_close = {}
    while i < text.length
      tag = text[i] == '<' ? text[i..-1][DEFINITION_LIST_TAG] : nil
      if tag
        i += tag.size
        name = tag[/\A<\/?([A-Za-z][\w:-]*)/, 1]
        if tag[1] != '/' && tag !~ /\/\s*>\z/ && name !~ DEFINITION_LIST_VOID
          key = name.downcase
          unless missing_close[key]
            close_at = definition_list_close_end(text, i, key)
            close_at ? i = close_at : missing_close[key] = true
          end
        end
        next
      end

      if text[i] =~ /[A-Za-z]/ && (i == 0 || text[i - 1] !~ /[A-Za-z0-9]/)
        url = text[i..-1][DEFINITION_LIST_URL]
        if url
          url = url.chomp(':')
          unless url.empty?
            i += url.size
            next
          end
        else
          i += 1 while i < text.length && text[i] =~ /[A-Za-z0-9+.-]/
          next
        end
      end

      return i if text[i] == ':'
      i += 1
    end
    nil
  end

  def definition_list_close_end(text, start, name)
    depth = 1
    i = start
    while (lt = text.index('<', i))
      tag = text[lt..-1][DEFINITION_LIST_TAG]
      i = tag ? lt + tag.size : lt + 1
      next unless tag
      tag_name = tag[/\A<\/?([A-Za-z][\w:-]*)/, 1]
      next unless tag_name && tag_name.downcase == name
      if tag[1] == '/'
        depth -= 1
        return i if depth == 0
      elsif tag !~ /\/\s*>\z/ && tag_name !~ DEFINITION_LIST_VOID
        depth += 1
      end
    end
    nil
  end

  def list_tag_for(tag)
    case tag
    when "#" then "ol"
    when "*" then "ul"
    when ";" then "dl"
    when ":" then "dl"
    end
  end

  def list_inner_tag_for(tag)
    case tag
    when "#" then "li"
    when "*" then "li"
    when ";" then "dt"
    when ":" then "dd"
    end
  end

end

end

require File.join(File.expand_path(File.dirname(__FILE__)), "wiki_buffer", "html_element")
require File.join(File.expand_path(File.dirname(__FILE__)), "wiki_buffer", "table")
require File.join(File.expand_path(File.dirname(__FILE__)), "wiki_buffer", "var")
require File.join(File.expand_path(File.dirname(__FILE__)), "wiki_buffer", "link")
# load all extensions
Dir[File.join(File.expand_path(File.dirname(__FILE__)), "extensions/*.rb")].each { |r| require r }
