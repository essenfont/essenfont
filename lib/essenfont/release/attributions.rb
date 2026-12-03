# frozen_string_literal: true

module Essenfont
  module Release
    # Attributions: typed reader for references/input-fonts/ATTRIBUTIONS.md,
    # the canonical per-donor attribution record.
    #
    # The file is a sequence of `## <Family>` sections, each a Markdown
    # table of `| **Field** | value |` rows optionally followed by prose
    # (FSung's "License and redistribution note"). This reader exposes the
    # table as a field hash and the prose as a single block, so the
    # license pack can quote the record without re-typing any statement.
    class Attributions
      DEFAULT_PATH = File.expand_path("../../../references/input-fonts/ATTRIBUTIONS.md", __dir__)

      # A font file name as it appears in a File / Files field, e.g.
      # "FSung-m.ttf (BMP), FSung-2.ttf (SIP)".
      FONT_FILE = /[\w.+-]+\.(?:ttf|otf|ttc|otc)/i

      # One `## ` section of the record.
      #   family  — the heading text
      #   fields  — {field label => value} from the table rows
      #   note    — the prose following the table (may be empty)
      Record = Struct.new(:family, :fields, :note, keyword_init: true) do
        # Font file names listed in the section's File / Files fields.
        # @return [Array<String>] lowercased basenames
        def file_names
          fields.values_at("File", "Files").compact.join(" ").scan(Attributions::FONT_FILE).map(&:downcase)
        end

        def author
          fields["Author"]
        end

        def source
          fields["Source"]
        end
      end

      # @param markdown [String] the ATTRIBUTIONS.md contents
      # @return [Array<Record>]
      def self.parse(markdown)
        records = []
        heading = nil
        fields = {}
        note = []
        seen_table = false

        markdown.each_line do |line|
          if line.start_with?("## ")
            records << Record.new(family: heading, fields: fields, note: note.join.rstrip) if heading
            heading = line.sub("## ", "").strip
            fields = {}
            note = []
            seen_table = false
          elsif heading.nil?
            next
          elsif line.lstrip.start_with?("|")
            cells = line.split("|")[1..-2]&.map(&:strip)
            next if cells.nil? || cells.size < 2 || cells[0].start_with?("---")

            seen_table = true
            fields[cells[0].delete("*").strip] = cells[1]
          elsif seen_table && (!line.strip.empty? || !note.empty?)
            # Prose after the table: kept verbatim (paragraph breaks included).
            note << line
          end
        end
        records << Record.new(family: heading, fields: fields, note: note.join.rstrip) if heading
        records
      end

      # @param path [String]
      # @return [Attributions]
      def self.load(path = DEFAULT_PATH)
        new(path: path)
      end

      # @param path [String, nil] ATTRIBUTIONS.md path (missing file = no records)
      # @param markdown [String, nil] record text (tests); wins over path
      def initialize(path: nil, markdown: nil)
        text = markdown || (path && File.exist?(path) ? File.read(path) : nil)
        @records = text ? Attributions.parse(text) : []
        freeze
      end

      # @return [Array<Record>]
      attr_reader :records

      # The record whose File / Files field lists this font file.
      # @param file_name [String] font file basename
      # @return [Record, nil]
      def find_by_file(file_name)
        target = file_name.to_s.downcase
        return nil if target.empty?

        @records.find { |r| r.file_names.include?(target) }
      end

      # The record with this exact `## ` heading.
      # @param family [String]
      # @return [Record, nil]
      def find_by_family(family)
        @records.find { |r| r.family == family.to_s }
      end
    end
  end
end
