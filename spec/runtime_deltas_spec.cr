require "spec"
require "../tools/scripts/json_writer"
require "../tools/scripts/lib/json_source"
require "../tools/scripts/lib/tags"
require "../tools/scripts/lib/materials"
require "../tools/scripts/lib/blocks"
require "../tools/scripts/lib/collision"
require "../tools/scripts/lib/entities"

def sample_blocks(deltas : JSON::Any, carry = {} of String => JSON::Any)
  report = JSON.parse(%({"minecraft:sample":{"properties":{"type":["normal","sticky"],"facing":["north","south"]},"states":[{"id":0},{"id":1},{"id":2},{"id":3}]}}))
  build_blocks(report, Tags.new(File.tempname("unused-tags")), [] of Tuple(String, Set(String)), carry,
    deltas, {} of String => Array(Tuple(String, Bool)), {} of String => Int32)
end

describe "runtime data deltas" do
  it "orders properties by vanilla state order rather than report key order" do
    blocks = sample_blocks(JSON.parse(%({"blocks":{"sample":{"hardness":1.0}}})))
    properties = blocks.first["states"].as(Array(JV))
    properties.map { |property| property.as(Hash(String, JV))["name"] }.should eq(["facing", "type"])
  end

  it "overrides carried hardness and can remove the correct-tool requirement" do
    carry = {"sample" => JSON.parse(%({"hardness":1.0,"harvestTools":{"0":true}}))}
    delta = JSON.parse(%({"blocks":{"sample":{"hardness":2.0,"requiresCorrectToolForDrops":false}}}))
    block = sample_blocks(delta, carry).first
    block["hardness"].should eq(2.0)
    block.has_key?("harvestTools").should be_false
  end

  it "keeps the correct-tool requirement when no tool meets it" do
    delta = JSON.parse(%({"blocks":{"sample":{"hardness":-1.0,"requiresCorrectToolForDrops":true}}}))
    sample_blocks(delta).first["harvestTools"].as(Hash(String, JV)).should be_empty
  end

  it "rejects new blocks without verified hardness" do
    expect_raises(Exception, /no hardness for block/) { sample_blocks(JSON.parse("{}")) }
  end

  it "overrides existing collision shapes with explicit state shapes" do
    blocks = [{"name" => "sample", "minStateId" => 0, "maxStateId" => 0} of String => JV]
    carry = JSON.parse(%({"blocks":{"sample":0},"shapes":{"0":[[0,0,0,1,1,1]]}}))
    delta = JSON.parse(%({"collisionShapes":{"sample":[[]]}}))
    result = JSON.parse(build_collision_shapes(blocks, carry, delta).to_json)
    shape_id = result["blocks"]["sample"][0].as_i
    result["shapes"][shape_id.to_s].as_a.should be_empty
  end

  it "overrides existing collision shapes with a verified archetype" do
    blocks = [{"name" => "sample", "minStateId" => 0, "maxStateId" => 0} of String => JV]
    carry = JSON.parse(%({"blocks":{"sample":0,"air":1},"shapes":{"0":[[0,0,0,1,1,1]],"1":[]}}))
    delta = JSON.parse(%({"collisionArchetype":{"sample":"air"}}))
    result = JSON.parse(build_collision_shapes(blocks, carry, delta).to_json)
    result["blocks"]["sample"].as_i.should eq(1)
  end

  it "keeps carried classifications when overriding entity dimensions" do
    registry = JSON.parse(%({"minecraft:entity_type":{"entries":{"minecraft:sample":{"protocol_id":0}}}}))
    carry = {"sample" => JSON.parse(%({"width":1.0,"height":1.0,"type":"animal","category":"Passive mobs"}))}
    delta = JSON.parse(%({"entities":{"sample":{"width":0.5,"height":0.6}}}))
    entities = JSON.parse(build_entities(registry, carry, delta, {} of String => JSON::Any).to_json)
    entities[0]["width"].as_f.should eq(0.5)
    entities[0]["height"].as_f.should eq(0.6)
    entities[0]["type"].as_s.should eq("animal")
  end

  it "applies a category-only delta without losing type or dimensions" do
    registry = JSON.parse(%({"minecraft:entity_type":{"entries":{"minecraft:sample":{"protocol_id":0}}}}))
    carry = {"sample" => JSON.parse(%({"width":0.5,"height":0.6,"type":"animal","category":"Passive mobs"}))}
    classify = {"sample" => JSON.parse(%({"type":"mob","category":"Other"}))}
    delta = JSON.parse(%({"entities":{"sample":{"category":"Hostile mobs"}}}))
    entity = JSON.parse(build_entities(registry, carry, delta, classify).first.to_json)
    entity["type"].as_s.should eq("mob")
    entity["category"].as_s.should eq("Hostile mobs")
    entity["width"].as_f.should eq(0.5)
    entity["height"].as_f.should eq(0.6)
  end

  it "applies a type-only delta without losing the carried category" do
    registry = JSON.parse(%({"minecraft:entity_type":{"entries":{"minecraft:sample":{"protocol_id":0}}}}))
    carry = {"sample" => JSON.parse(%({"width":0.5,"height":0.6,"type":"animal","category":"Passive mobs"}))}
    classify = {"sample" => JSON.parse(%({"type":"mob"}))}
    delta = JSON.parse(%({"entities":{"sample":{"type":"ambient"}}}))
    entity = JSON.parse(build_entities(registry, carry, delta, classify).first.to_json)
    entity["type"].as_s.should eq("ambient")
    entity["category"].as_s.should eq("Passive mobs")
    entity["width"].as_f.should eq(0.5)
    entity["height"].as_f.should eq(0.6)
  end

  it "prefers current classifications over carry and only fills missing fields from fallback" do
    registry = JSON.parse(%({"minecraft:entity_type":{"entries":{"minecraft:sample":{"protocol_id":0}}}}))
    carry = {"sample" => JSON.parse(%({"width":0.5,"height":0.6,"type":"animal"}))}
    fallback = {"sample" => JSON.parse(%({"type":"ambient","category":"Passive mobs"}))}
    delta = JSON.parse("{}")
    entity = JSON.parse(build_entities(registry, carry, delta, {} of String => JSON::Any, fallback).first.to_json)
    entity["type"].as_s.should eq("animal")
    entity["category"].as_s.should eq("Passive mobs")

    classify = {"sample" => JSON.parse(%({"type":"mob"}))}
    entity = JSON.parse(build_entities(registry, carry, delta, classify, fallback).first.to_json)
    entity["type"].as_s.should eq("mob")
    entity["category"].as_s.should eq("Passive mobs")
  end

  it "reproduces 26.4 entities from 26.3 carry data and 26.2 classifications" do
    root = File.join(__DIR__, "..")
    carry = load_json(File.join(root, "data/26.3/entities.json")).as_a.to_h { |e| {e["name"].as_s, e} }
    classify = load_json(File.join(root, "data/26.2/entities.json")).as_a.to_h { |e| {e["name"].as_s, e} }
    delta = load_json(File.join(root, "tools/deltas/26.4.json"))
    expected = load_json(File.join(root, "data/26.4/entities.json"))
    entries = expected.as_a.to_h { |e| {"minecraft:#{e["name"].as_s}", {"protocol_id" => e["id"].as_i}} }
    registry = JSON.parse({"minecraft:entity_type" => {"entries" => entries}}.to_json)

    JSON.parse(build_entities(registry, carry, delta, classify).to_json).should eq(expected)
  end

  it "rejects new entities without verified dimensions" do
    registry = JSON.parse(%({"minecraft:entity_type":{"entries":{"minecraft:sample":{"protocol_id":0}}}}))
    expect_raises(Exception, /no dimensions for entity/) do
      build_entities(registry, {} of String => JSON::Any, JSON.parse("{}"), {} of String => JSON::Any)
    end
  end
end
