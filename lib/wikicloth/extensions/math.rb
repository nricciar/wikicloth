require 'open3'
require 'shellwords'

module WikiCloth
  class MathExtension < Extension

    # <math>latex markup</math>
    #
    element 'math', :skip_html => true, :run_globals => false do |buffer|

      blahtex_path = @options[:blahtex_path] || '/usr/bin/blahtex'
      blahtex_png_path = @options[:blahtex_png_path] || '/tmp'
      blahtex_options = @options[:blahtex_options] || '--texvc-compatible-commands --mathml-version-1-fonts --disallow-plane-1 --spacing strict'
      blahtex_options = Shellwords.split(blahtex_options) unless blahtex_options.is_a?(Array)

      if File.exist?(blahtex_path)
        begin
          # pass tex markup to blahtex
          response, _ = Open3.capture2(blahtex_path, *blahtex_options, '--png', '--mathml',
            '--png-directory', blahtex_png_path, :stdin_data => buffer.element_content)

          xml_response = Nokogiri::XML(response)
          node = xml_response.at_xpath(@options[:blahtex_html_prefix] ? "/*/png/md5" : "/*/mathml/markup")
          raise(xml_response.text.strip) if node.nil?

          if @options[:blahtex_html_prefix]
            # render as embedded image
            "<img src=\"#{Sanitizer.escape(File.join(@options[:blahtex_html_prefix],"#{node.text}.png"))}\" />"
          else
            # render as mathml
            "<math xmlns=\"http://www.w3.org/1998/Math/MathML\">#{node.children.to_s}</math>"
          end
        rescue => err
          # blahtex error
          "<span class=\"error\">#{I18n.t("unable to parse mathml", :error => Sanitizer.escape(err.message))}</span>"
        end
      else
        # without blahtex leave the tex markup for something like MathJax or
        # KaTeX, with everything that could be wiki markup escaped
        tex = buffer.element_content.gsub(/[^\w\s]|_/) { |c| "&##{c.ord};" }
        "<span class=\"math\">\\(#{tex}\\)</span>"
      end
    end

  end
end
