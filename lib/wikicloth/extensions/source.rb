begin
  require 'pygments.rb'
rescue LoadError
end

require 'open3'
require 'shellwords'

module WikiCloth
  class SourceExtension < Extension

    VALID_LANGUAGES = [ 'as','applescript','arm','asp','asm','awk','bat','bibtex','bbcode','bison','lua',
      'bms','boo','c','c++','cc','cpp','cxx','h','hh','hpp','hxx','clojure','cbl','cob','cobol','cfc','cfm',
      'coldfusion','csharp','cs','css','d','diff','patch','erlang','erl','hrl','go','hs','haskell','html',
      'htm','xml','xhtml','httpd','js','javascript','matlab','m','perl','cgi','pl','plex','plx','pm','php',
      'php3','php4','php5','php6','python','py','ruby','rb' ]

    # <source lang="language">source code</source>
    #
    element 'source', :skip_html => true, :run_globals => false do |buffer|

      highlight_path = @options[:highlight_path] || '/usr/bin/highlight'
      highlight_options = @options[:highlight_options] || '--inline-css'

      content = buffer.element_content
      content = $1 if content =~ /^\s*\n(.*)$/m
      error = nil

      lang = buffer.element_attributes['lang'].to_s.strip.downcase

      if lang.empty?
        error = I18n.t("lang attribute is required")
      elsif !SourceExtension::VALID_LANGUAGES.include?(lang)
        error = I18n.t("unknown lang", :lang => Sanitizer.escape(lang))
      elsif defined?(Pygments)
        begin
          # inline styles, style elements do not survive the sanitizer
          content = Pygments.highlight(content, :lexer => lang, :options => { :noclasses => true }).gsub(/<\/?pre[^>]*>/, '')
        rescue => err
          error = Sanitizer.escape(err.message)
        end
      elsif File.exist?(highlight_path)
        begin
          highlight_options = Shellwords.split(highlight_options) unless highlight_options.is_a?(Array)
          content, _ = Open3.capture2(highlight_path, *highlight_options, '-f', '--syntax', lang, :stdin_data => "#{content}\n")
        rescue => err
          error = Sanitizer.escape(err.message)
        end
      else
        # quotes are escaped as well, '' is wiki markup
        content = Sanitizer.escape(content).gsub("'", '&#39;')
      end

      if error.nil?
        "<pre>#{content}</pre>"
      else
        "<span class=\"error\">#{error}</span>"
      end
    end

  end
end
