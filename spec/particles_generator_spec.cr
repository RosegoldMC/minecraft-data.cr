require "spec"
require "../tools/scripts/json_writer"
require "../tools/scripts/lib/particles"

describe "particle asset generator" do
  it "recognizes the new float payload types" do
    path = File.tempname("particles")
    File.write(path, <<-JAVA)
      public static final ParticleType<WaterCurrentDownParticleOptions> CURRENT_DOWN = register("current_down", false, WaterCurrentDownParticleOptions::codec, WaterCurrentDownParticleOptions::streamCodec);
      public static final ParticleType<BubbleColumnUpParticleOptions> BUBBLE_COLUMN_UP = register("bubble_column_up", false, BubbleColumnUpParticleOptions::codec, BubbleColumnUpParticleOptions::streamCodec);
      JAVA

    particles = build_particles(path).map(&.as(Hash(String, JV)))
    particles.map { |entry| entry["name"] }.should eq(["minecraft:current_down", "minecraft:bubble_column_up"])
    particles.map { |entry| entry["codec"] }.should eq(["water_current_down", "bubble_column_up"])
  ensure
    File.delete(path) if path && File.exists?(path)
  end

  it "rejects an unrecognized registration" do
    path = ""
    path = File.tempname("particles")
    File.write(path, "public static final ParticleType<UnknownParticleOptions> UNKNOWN = register(\"unknown\", false);\n")

    expect_raises(Exception, /Unknown particle option/) { build_particles(path) }
  ensure
    File.delete(path) if path && File.exists?(path)
  end

  it "rejects a registration whose declaration format changes" do
    path = ""
    path = File.tempname("particles")
    File.write(path, "public static final WeirdParticleType UNKNOWN = register(\"unknown\", false);\n")

    expect_raises(Exception, /Unrecognized particle registration/) { build_particles(path) }
  ensure
    File.delete(path) if path && File.exists?(path)
  end
end
