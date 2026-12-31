require 'cgi'
require 'loofah'
require 'strscan'

module WikiCloth

  # Allowlist sanitizer for rendered html, plus the escaping helpers used while
  # rendering.
  #
  # Wiki functions can slice up and glue together html that was already
  # rendered, so escaping each piece as it is produced can not catch
  # everything. The finished document therefore gets a final pass here.
  #
  # The pass works on tokens rather than a parsed tree: a "<" survives only as
  # the start of an allowed tag, which is written back out with its attributes
  # filtered and quoted. Anything else becomes &lt;. The result does not depend
  # on how forgiving the parser of the browser is, and allowed markup keeps its
  # structure.
  module Sanitizer

    MATHML_ELEMENTS = %w(math mrow mi mn mo mtext mspace mfrac msqrt mroot msub msup msubsup munder mover
      munderover mtable mtr mtd mstyle mpadded mphantom mfenced menclose mmultiscripts mprescripts none)
    MATHML_ATTRIBUTES = %w(xmlns display mathvariant fontstyle fontweight fontfamily stretchy fence separator
      lspace rspace linethickness columnalign rowalign columnspacing rowspacing accent accentunder displaystyle
      scriptlevel movablelimits minsize maxsize mathsize mathcolor mathbackground form symmetric largeop depth
      open close separators)

    # not available to wiki text, but harmless when a handler returns them
    EXTRA_ELEMENTS = %w(br hr caption col colgroup cite q kbd samp var mark small time wbr bdi bdo dfn address
      section article nav aside header footer figure figcaption details summary) + MATHML_ELEMENTS
    EXTRA_ATTRIBUTES = %w(target)

    # none of these can execute script
    ALLOWED_PROTOCOLS = %w(http https ftp ftps sftp mailto irc ircs news nntp tel sms geo git svn ssh magnet xmpp)
    URL_ATTRIBUTES = %w(href src action formaction poster cite background longdesc data xlink:href)
    DATA_IMAGE = /\Adata:image\/(png|gif|jpe?g|webp);base64,[a-z0-9+\/=]*\z/i

    # harmless css that wikis use and loofah does not know about
    EXTRA_CSS = /\A\s*(?:-moz-|-webkit-)?(?:column-(?:count|width|gap)|word-wrap|word-break|overflow-wrap)\s*:\s*[\w.%\- ]+\z/i

    ENTITY = /&(?!(?:[a-zA-Z][a-zA-Z0-9]*|#\d+|#[xX]\h+);)/
    ESCAPES = { '&' => '&amp;', '<' => '&lt;', '>' => '&gt;', '"' => '&quot;' }

    class << self

      # Escape text for use in html or in a double quoted attribute. Entities
      # that are already there are left alone.
      def escape(text)
        text.to_s.gsub(ENTITY, '&amp;').gsub(/[<>"]/, ESCAPES)
      end

      # Plain text of a piece of html, escaped for use in an attribute
      def text_only(html)
        escape(html.to_s.gsub(/<[^<>]*>/, ''))
      end

      # Copy of text that is guaranteed to be valid UTF-8
      def utf8(text)
        text = text.to_s
        text = text.dup.force_encoding(Encoding::UTF_8) if text.encoding == Encoding::BINARY
        text = text.encode(Encoding::UTF_8, :invalid => :replace, :undef => :replace)
        text.valid_encoding? ? text : text.scrub
      end

      # The url scheme as a browser would see it, nil for a relative url
      def url_scheme(url)
        $1.downcase if CGI.unescapeHTML(url.to_s).gsub(/[\x00-\x20\x7f]/, '') =~ /\A([a-z][a-z0-9+.\-]*):/i
      end

      def safe_url?(url, options={})
        # behavior switches like __TOC__ are taken out later on, a protocol
        # could be hidden behind one
        [url.to_s, url.to_s.gsub(/__\w+__/, '')].uniq.all? { |x|
          scheme = url_scheme(x)
          scheme.nil? || protocols(options).include?(scheme)
        }
      end

      # Urls with a protocol that is not allowed are turned into a relative
      # url. Page names can contain a colon ("Help:Links"), those become a
      # working link while "javascript:..." is no longer run.
      def safe_url(url, options={})
        safe_url?(url, options) ? url.to_s : "./#{url.to_s.sub(/\A[\x00-\x20\x7f]+/, '')}"
      end

      def safe_css(css)
        extra, rest = css.split(";").partition { |x| x =~ EXTRA_CSS }
        Loofah::HTML5::Scrub.scrub_css(rest.join(";")) + extra.collect { |x| "#{x.strip};" }.join
      end

      # Parse html attributes into a hash, the first one wins on duplicates
      def parse_attributes(data)
        ret = {}
        data.to_s.scan(/([^\s"'<>\/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'<>]+)))?/) do |name,double,single,bare|
          name = name.downcase
          ret[name] = double || single || bare || "" unless ret.has_key?(name)
        end
        ret
      end

      # Attributes as html, without the ones wiki text is not allowed to use
      def wiki_attributes(data)
        parse_attributes(data).collect { |name,value|
          next unless WikiBuffer::HTMLElement::ALLOWED_ATTRIBUTES.include?(name)
          value = clean_attribute(nil, name, value, {})
          " #{name}=\"#{value}\"" unless value.nil?
        }.join
      end

      def sanitize(html, options={})
        elements   = allowed(options, :allowed_elements, WikiBuffer::HTMLElement::ALLOWED_ELEMENTS + EXTRA_ELEMENTS)
        attributes = allowed(options, :allowed_attributes, WikiBuffer::HTMLElement::ALLOWED_ATTRIBUTES + EXTRA_ATTRIBUTES)
        ret = +""
        scanner = StringScanner.new(html)

        until scanner.eos?
          if text = scanner.scan(/[^<]+/)
            ret << text
          elsif comment = scanner.scan(/<!--[^<>\-]*-->/)
            ret << comment
          else
            start = scanner.pos
            tag = scan_tag(scanner, elements, attributes, options)
            if tag.nil?
              scanner.pos = start + 1
              tag = '&lt;'
            end
            ret << tag
          end
        end
        ret
      end

      private

      def allowed(options, key, defaults)
        (defaults + Array(options[key]).collect { |x| x.to_s.downcase }).uniq
      end

      def protocols(options)
        allowed(options, :allowed_protocols, ALLOWED_PROTOCOLS).collect { |x| x.chomp(':') }
      end

      # Read a tag and return it cleaned up, nil if it is malformed or not allowed
      def scan_tag(scanner, elements, attributes, options)
        return nil unless scanner.skip(/<(\/?)([a-zA-Z][a-zA-Z0-9]*)(?=[\s\/>])/)
        closing, name = scanner[1], scanner[2].downcase
        return nil unless elements.include?(name)

        attrs = {}
        until scanner.skip(/\s*(\/?)>/)
          return nil unless scanner.skip(/\s+|\/(?=[^>])/)
          next unless scanner.skip(/[^\s"'<>\/=]+/)
          key, value = scanner.matched.downcase, ""
          if scanner.skip(/\s*=\s*/)
            return nil unless scanner.skip(/"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)/)
            value = scanner[1] || scanner[2] || scanner[3]
          end
          attrs[key] = value unless attrs.has_key?(key)
        end
        return "</#{name}>" unless closing.empty?

        self_closing = scanner[1].empty? ? "" : " /"
        ret = +"<#{name}"
        attrs.each do |key,value|
          next unless attributes.include?(key) || (MATHML_ELEMENTS.include?(name) && MATHML_ATTRIBUTES.include?(key))
          value = clean_attribute(name, key, value, options)
          ret << " #{key}=\"#{value}\"" unless value.nil?
        end
        ret << self_closing << ">"
      end

      def clean_attribute(element, name, value, options)
        case
        when URL_ATTRIBUTES.include?(name)
          # browsers know more entities than CGI does ("&colon;"), the ones
          # that are not decoded here end up as plain text
          url = CGI.unescapeHTML(value)
          url = safe_url(url, options) unless element == "img" && url =~ DATA_IMAGE
          url.gsub(/[&<>"]/, ESCAPES)
        when name == "style"
          css = safe_css(CGI.unescapeHTML(value))
          css.empty? ? nil : css.gsub(/[&<>"]/, ESCAPES)
        when name == "xmlns"
          value if value == "http://www.w3.org/1998/Math/MathML"
        else
          escape(value)
        end
      end

    end

  end

end
