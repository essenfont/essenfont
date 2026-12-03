# frozen_string_literal: true

require "spec_helper"

RSpec.describe Essenfont::Release::LicenseText do
  let(:donor_dir) do
    ENV.fetch("ESSENFONT_DONOR_DIR",
              File.expand_path("../../../references/input-fonts", __dir__))
  end
  let(:multani_path) { File.join(donor_dir, "NotoSansMultani-Regular.ttf") }
  let(:fsung_path)   { File.join(donor_dir, "FSung-m.ttf") }

  let(:attributions) { Essenfont::Release::Attributions.load }
  let(:ofl_text)     { described_class::Ofl.license_text }

  let(:ofl_entry) do
    Essenfont::Manifest::Entry.new(
      "label" => "noto-sans-multani", "family" => "Noto Sans Multani",
      "file" => multani_path, "license" => "OFL",
      "url" => "https://github.com/notofonts/multani", "author" => "Google (Noto Project)"
    )
  end

  let(:fsung_entry) do
    Essenfont::Manifest::Entry.new(
      "label" => "fsung-m", "family" => "Full-Sung",
      "file" => fsung_path, "license" => "FSung-NC",
      "url" => "https://drive.google.com/file/d/1m0-WYAXbEz3lxJrti25ZvWv6LkHjMp2X/view",
      "author" => "F.G. Wang (fgwang.blogspot.com)"
    )
  end

  def resolve(entry)
    described_class.resolve(
      entry,
      name_records: described_class.donor_name_records(entry),
      attribution: attributions.find_by_file(File.basename(entry.file.to_s)),
      ofl_text: ofl_text
    )
  end

  describe "OFL donors" do
    before { skip "donor fonts missing" unless File.exist?(multani_path) }

    it "ships the donor's nameID 0 copyright and nameID 13 notice with the OFL 1.1 text" do
      name = Fontisan::FontLoader.load(multani_path, mode: Fontisan::LoadingModes::METADATA).table("name")
      text = resolve(ofl_entry)

      expect(text.license).to eq("OFL")
      expect(text.title).to eq("SIL Open Font License 1.1")
      expect(text.copyright).to eq(name.english_name(0))
      expect(text.copyright).to include("Noto Project Authors")
      expect(text.notice).to eq(name.english_name(13))
      expect(text.body).to start_with("SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007")
      expect(text.body).to include("PERMISSION & CONDITIONS")
      expect(text.attribution).to be_nil
    end

    it "accepts the OFL-1.1 spelling used as the Entry default" do
      entry = Essenfont::Manifest::Entry.new("label" => :x, "license" => "OFL-1.1",
                                             "file" => multani_path, "author" => "Someone")
      expect(resolve(entry).title).to eq("SIL Open Font License 1.1")
    end

    it "takes the copyright from the attribution record when the font yields no nameID 0" do
      # Kelly Tolong 4 is listed in ATTRIBUTIONS.md; resolve it the way a
      # path_local_only donor that is not on disk would be resolved.
      path = File.join(donor_dir, "kellytolong4.ttf")
      skip "kellytolong4.ttf missing" unless File.exist?(path)

      entry = Essenfont::Manifest::Entry.new("label" => "kelly-tolong-4", "file" => path, "license" => "OFL")
      attribution = attributions.find_by_file("kellytolong4.ttf")
      text = described_class.resolve(entry, name_records: {}, attribution: attribution, ofl_text: ofl_text)

      expect(text.attribution).to eq(attribution)
      expect(text.copyright).to include("Tolong Siki community (tolongsiki.com)")
      expect(text.body).to eq(ofl_text)
    end

    it "falls back to the manifest author when there is neither a font nor an attribution record" do
      entry = Essenfont::Manifest::Entry.new("label" => "lost", "file" => "/nope/lost.ttf",
                                             "license" => "OFL", "author" => "Unicode Consortium")
      text = described_class.resolve(entry, name_records: {}, attribution: nil, ofl_text: ofl_text)

      expect(text.copyright).to eq("Unicode Consortium")
    end
  end

  describe "FSung-NC donors" do
    before { skip "donor fonts missing" unless File.exist?(fsung_path) }

    it "quotes the Chinese grant and the English redistribution note from ATTRIBUTIONS.md" do
      fsung = attributions.find_by_file("FSung-m.ttf")
      text = resolve(fsung_entry)

      expect(text.license).to eq("FSung-NC")
      expect(text.attribution).to eq(fsung)
      expect(text.copyright).to eq("F.G. Wang (fgwang.blogspot.com) — expert CJK fontographer")
      expect(text.body).to eq("#{fsung.fields['License statement (zh)']}\n\n#{fsung.note}")
      expect(text.body).to include("請勿用做任何形式的商業營利行為")
      expect(text.body).to include("NOT OFL")
      expect(text.body).to include("no-commercial-use restriction on the FSung-derived portion")
    end

    it "refuses a donor that no ATTRIBUTIONS.md record lists" do
      entry = Essenfont::Manifest::Entry.new("label" => "fsung-9", "file" => "/nope/FSung-9.ttf",
                                             "license" => "FSung-NC", "author" => "Someone")
      expect { described_class.resolve(entry, name_records: {}, attribution: nil, ofl_text: ofl_text) }
        .to raise_error(described_class::UnresolvedError, /fsung-9: no ATTRIBUTIONS.md record/)
    end
  end

  describe "unresolvable donors" do
    it "refuses a license that has no resolver instead of shipping a placeholder" do
      entry = Essenfont::Manifest::Entry.new("label" => "odd", "file" => "/nope/odd.ttf",
                                             "license" => "Proprietary", "author" => "Someone")
      expect { described_class.resolve(entry, name_records: {}, attribution: nil, ofl_text: ofl_text) }
        .to raise_error(described_class::UnresolvedError, /odd: no license text for license "Proprietary"/)
    end

    it "refuses an OFL donor with no copyright notice from any source" do
      entry = Essenfont::Manifest::Entry.new("label" => "anon", "file" => "/nope/anon.ttf", "license" => "OFL")
      expect { described_class.resolve(entry, name_records: {}, attribution: nil, ofl_text: ofl_text) }
        .to raise_error(described_class::UnresolvedError, /anon: no copyright notice/)
    end

    it "refuses OFL donors when the OFL template is unavailable" do
      entry = Essenfont::Manifest::Entry.new("label" => "x", "file" => "/nope/x.ttf",
                                             "license" => "OFL", "author" => "Someone")
      expect { described_class.resolve(entry, name_records: {}, attribution: nil, ofl_text: nil) }
        .to raise_error(described_class::UnresolvedError, /x: SIL OFL 1.1 text is unavailable/)
      expect { described_class::Ofl.license_text("/nope/LICENSE") }
        .to raise_error(described_class::UnresolvedError, /SIL Open Font License 1.1 text not found/)
    end
  end

  describe "Ofl.license_text" do
    it "is the OFL body of the repo LICENSE without essenfont's own COPYRIGHT and NOTICE" do
      expect(ofl_text).to start_with("SIL OPEN FONT LICENSE Version 1.1")
      expect(ofl_text).to end_with("OTHER DEALINGS IN THE FONT SOFTWARE.\n")
      expect(ofl_text).not_to include("Fontist Project")
      expect(ofl_text).not_to include("Composite licensing")
    end
  end

  describe ".donor_name_records" do
    it "reads nameID 0 and 13 from the donor font in metadata mode" do
      skip "donor fonts missing" unless File.exist?(multani_path)

      records = described_class.donor_name_records(ofl_entry)
      expect(records.keys).to eq([0, 13])
      expect(records[0]).to include("Noto Project Authors")
    end

    it "yields an empty Hash for a donor that is not on disk" do
      entry = Essenfont::Manifest::Entry.new("label" => "absent", "file" => "/nope/absent.ttf")
      expect(described_class.donor_name_records(entry)).to be_empty
    end
  end
end
