# frozen_string_literal: true

require "digest"
require "fontisan"

module Essenfont
  module Release
    # WoffEncoder: encodes per-plane WOFF + WOFF2 from the per-plane TTFs.
    #
    # Every per-plane TTF in the release directory is encoded — one file
    # per OTC face, so a plane split across several faces yields
    # `Essenfont-<Plane>-1.woff2` … `Essenfont-<Plane>-k.woff2`
    # (essenfont/essenfont#72) — under the same stem as its TTF.
    #
    # Uses fontisan's Ruby API (WoffWriter + Woff2Encoder). Cache-aware —
    # skips re-encoding when the source TTF's sha256 hasn't changed.
    module WoffEncoder
      module_function

      # @param out_dir [String] directory containing the per-plane TTFs
      # @param cache [Essenfont::BuildCache, nil] optional file cache
      def encode(out_dir:, cache: Essenfont::BuildCache.new)
        per_plane_ttfs(out_dir).each do |ttf|
          stem = Release.per_plane_stem(ttf)
          ttf_sha = Digest::SHA256.file(ttf).hexdigest[0, 16]
          woff_path = File.join(out_dir, "Essenfont-#{stem}.woff")
          woff2_path = File.join(out_dir, "Essenfont-#{stem}.woff2")

          woff_cached = encode_one(cache, "ttf-#{ttf_sha}", "Essenfont-#{stem}.woff",
                                   woff_path, ttf, :woff)
          woff2_cached = encode_one(cache, "ttf-#{ttf_sha}", "Essenfont-#{stem}.woff2",
                                    woff2_path, ttf, :woff2)

          puts "  #{stem}: #{woff_cached || woff2_cached ? 'cache' : 'encoded'}"
        end
      end

      def encode_one(cache, key, artifact, output_path, ttf_path, format)
        cache.fetch_or_build_file(key, artifact, output_path) do
          font = Fontisan::FontLoader.load(ttf_path)
          case format
          when :woff
            File.binwrite(output_path, Fontisan::Converters::WoffWriter.new.convert(font))
          when :woff2
            File.binwrite(output_path, Fontisan::Converters::Woff2Encoder.new.convert(font)[:woff2_binary])
          end
        end
      end

      # @param out_dir [String]
      # @return [Array<String>] paths of the per-plane TTFs, sorted by stem
      def per_plane_ttfs(out_dir)
        Dir.glob(File.join(out_dir, "Essenfont-*.ttf"))
           .select { |path| Release.per_plane_stem(path) }
           .sort
      end
    end
  end
end
