# frozen_string_literal: true

module Essenfont
  module Otc
    # PerPlaneExport: which files the per-plane export writes and how
    # they are named — one TTF per face of the collection, in the OTC's
    # face order (essenfont/essenfont#72).
    #
    # A plane that is a single face keeps `Essenfont-<Plane>.ttf`. A
    # plane that the 65,535-glyph cap splits across k faces ships k
    # files, `Essenfont-<Plane>-1.ttf` … `Essenfont-<Plane>-k.ttf`: no
    # single-face file can carry a split plane.
    module PerPlaneExport
      # One collection face as the per-plane export writes it:
      #   subfont    — the Stitcher subfont it is written from
      #   plane      — plane short name (BMP, SMP, …)
      #   number     — plane number
      #   face       — 1-based face number within a split plane, nil
      #                when the plane is a single face
      #   face_count — faces of this plane in the collection
      #   stem       — file stem, "<Plane>" or "<Plane>-<n>"
      #   path       — output path, "Essenfont-<stem>.ttf"
      Face = Struct.new(:subfont, :plane, :number, :face, :face_count, :stem, :path,
                        keyword_init: true)

      module_function

      # @param blueprint [Fontisan::Stitcher::PartitionStrategy::Blueprint]
      # @param out_dir [String]
      # @return [Array<Face>] one per collection face, in face order
      def faces(blueprint, out_dir)
        catalog = Essenfont::UcodeRef.catalog
        faces = blueprint.names.map do |subfont|
          number = subfont.to_s.sub("plane_", "").to_i
          plane = catalog.find_plane(number)
          Face.new(subfont: subfont, number: number, plane: plane&.short_name&.to_s || subfont.to_s)
        end

        faces.group_by(&:number).each_value do |group|
          split = group.size > 1
          group.each_with_index do |face, index|
            face.face = split ? index + 1 : nil
            face.face_count = group.size
            face.stem = Naming.face_stem(face.plane, face.face)
            face.path = File.join(out_dir, "Essenfont-#{face.stem}.ttf")
          end
        end
        faces
      end
    end
  end
end
