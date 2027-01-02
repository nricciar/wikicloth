require 'builder'
require 'i18n'
require 'securerandom'
I18n::Backend::Simple.send(:include, I18n::Backend::Fallbacks) if defined?(I18n::Backend::Simple)
I18n.load_path += Dir[File.join(File.expand_path(File.dirname(__FILE__)), "../lang/*.yml")].collect { |f| f }

require File.join(File.expand_path(File.dirname(__FILE__)), "wikicloth", "version")
require File.join(File.expand_path(File.dirname(__FILE__)), "wikicloth", "core_ext")
require File.join(File.expand_path(File.dirname(__FILE__)), "wikicloth", "sanitizer")
require File.join(File.expand_path(File.dirname(__FILE__)), "wikicloth", "namespaces")
require File.join(File.expand_path(File.dirname(__FILE__)), "wikicloth", "extension")
require File.join(File.expand_path(File.dirname(__FILE__)), "wikicloth", "section")
require File.join(File.expand_path(File.dirname(__FILE__)), "wikicloth", "wiki_buffer")
require File.join(File.expand_path(File.dirname(__FILE__)), "wikicloth", "wiki_link_handler")
require File.join(File.expand_path(File.dirname(__FILE__)), "wikicloth", "parser")

String.send(:include, ExtendedString)

module WikiCloth

  class WikiCloth

    def initialize(opt={})
      self.options.merge!(opt)
      self.options[:extensions] ||= []
      self.options[:link_handler] = opt[:link_handler] unless opt[:link_handler].nil?
      self.load(opt[:data],opt[:params]) unless opt[:data].nil?
    end

    def load(data,p={})
      data = Sanitizer.utf8(data)
      count = 0
      # open sections as [heading level, list the sections are added to]
      open_sections = [[1, self.sections]]

      # parse wiki document into sections
      data.each_line do |line|
        if line =~ WikiBuffer::HEADING
          level, title = $1.length, $2.gsub(/<!--.*?-->/,'').strip
          open_sections.pop while open_sections.last[0] > level && open_sections.size > 1
          open_sections << [level, open_sections.last[1][-1].children] if level > open_sections.last[0]
          open_sections.last[1] << Section.new(line, get_id_for(heading_text(title).gsub(/\s+/,'_')))
          count += 1
        else
          open_sections.last[1][-1] << line
        end
      end

      # if we find template variables assume document is
      # a template
      self.sections.first.template = true if data =~ /\{\{\{\s*([A-Za-z0-9]+)\s*\}\}\}/

      # If there are more than four sections enable automatic
      # table of contents
      self.sections.first.auto_toc = true unless count < 4 || data =~ /__(NO|)TOC__/

      self.params = p
    end

    def render(opt={})
      self.options = { :noedit => false, :fast => true, :output => :html, :link_handler => self.link_handler, 
	:params => self.params, :sections => self.sections }.merge(self.options).merge(opt)
      # things that belong to a single render. params are copied because the
      # document can change them, and they might be shared by the application
      self.options.merge!(:params => (options[:params] || {}).dup, :buffer => nil, :expansion_size => 0, :expansion_limit_reached => false,
        :template_token => SecureRandom.hex(16))
      self.options[:link_handler].params = options[:params]

      locale = self.options[:locale] || I18n.locale
      locale = I18n.default_locale unless I18n.locale_available?(locale)
      self.options[:locale] = locale if self.options[:locale]

      I18n.with_locale(locale) do
        data = self.sections.collect { |s| s.render(self.options) }.join
        data.gsub!(/<!--.*?-->/m,"")
        data << "\n" if data.last(1) != "\n"
        data << "garbage"
        self.options[:document_size] = data.size

        buffer = WikiBuffer.new("",options)

        if self.options[:fast]
          until data.empty?
            case data
            when /\A\w+/
              data = $'
              buffer.add_word($&)
            when /\A[^\w]+(\w|)/m
              data = $'
              $&.each_char { |c| buffer.add_char(c) }
            end
          end
        else
          data.each_char { |c| buffer.add_char(c) }
        end

        buffer.eof()
        ret = buffer.send("to_#{self.options[:output]}")
        ret += "\n<p class=\"error\">#{I18n.t('expansion limit reached')}</p>" if self.options[:expansion_limit_reached]
        self.options[:output] == :html && self.options[:sanitize] != false ? Sanitizer.sanitize(ret, self.options) : ret
      end
    end

    def sections
      @sections ||= [Section.new]
    end

    def to_html(opt={})
      self.render(opt.merge(:output => :html))
    end

    def link_handler
      self.options[:link_handler] ||= WikiLinkHandler.new
    end

    def params
      @page_params ||= {}
    end

    def options
      @options ||= {}
    end

    def method_missing(method, *args)
      if self.link_handler.respond_to?(method)
        self.link_handler.send(method, *args)
      else
        super(method, *args)
      end
    end

    protected
    def sections=(val)
      @sections = val
    end

    # Heading without the markup of links, and without bold and italic tags (the
    # quotes are removed by get_id_for). WikiBuffer#gen_heading gets the rendered
    # heading, both have to end up with the same id.
    def heading_text(title)
      title.gsub(/\[\[([^\[\]|]+)(?:\|([^\[\]|]*)[^\[\]]*)?\]\]/) {
        page, label = $1, $2
        label = WikiLinkHandler.new.send(:pipe_trick, page) if label && label.strip.empty?
        (label || page).strip
      }.gsub(/\[mailto:([^\s\[\]]+)[^\[\]]*\]/,'\1').
        gsub(/\[((?:[a-z]+:\/\/|[?\/])[^\s\[\]]*) ([^\[\]]+)\]/) { Sanitizer.safe_url?($1, self.options) ? $2.strip : $& }.
        gsub(WikiBuffer::HEADING_MARKUP,'')
    end

    def get_id_for(val)
      val.gsub!(/[^A-Za-z0-9_[:^ascii:]]+/,'')
      @idmap ||= {}
      @idmap[val] ||= 0
      @idmap[val] += 1
      @idmap[val] == 1 ? val : "#{val}-#{@idmap[val]}"
    end

    def options=(val)
      @options = val
    end

    def params=(val)
      @page_params = val
    end

  end

end
