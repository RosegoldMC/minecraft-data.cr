def proptype(values : Array(String)) : Tuple(String, Int32)
  if values == ["true", "false"]
    {"bool", 2}
  elsif values.all? { |v| !v.empty? && v.each_char.all?(&.ascii_number?) }
    {"int", values.size}
  else
    {"enum", values.size}
  end
end

def build_blocks(blocks_report : JSON::Any, tags : Tags, ordered : Array(Tuple(String, Set(String))),
                 carry_by_name : Hash(String, JSON::Any), deltas : JSON::Any,
                 tool_rules : Hash(String, Array(Tuple(String, Bool))),
                 item_ids : Hash(String, Int32)) : Array(Hash(String, JV))
  delta_blocks = deltas["blocks"]?
  out = [] of Hash(String, JV)
  blocks_report.as_h.each do |full_name, bdef|
    name = strip_ns(full_name)
    state_ids = bdef["states"].as_a.map(&.["id"].as_i)

    states = [] of JV
    if props = bdef["properties"]?.try(&.as_h)
      props.keys.sort.each do |pname|
        pvals = props[pname].as_a.map(&.as_s)
        t, nv = proptype(pvals)
        st = {} of String => JV
        st["name"] = pname
        st["type"] = t
        st["num_values"] = nv
        vals = [] of JV
        pvals.each { |x| vals << x }
        st["values"] = vals
        states << st
      end
    end

    carried = carry_by_name[name]?
    delta = delta_blocks.try(&.[name]?)
    hardness : JV = delta.try(&.["hardness"]?) || carried.try(&.["hardness"]?) ||
      raise "no hardness for block '#{name}': add to deltas.blocks"

    requires_tool = if override = delta.try(&.["requiresCorrectToolForDrops"]?)
                      override.as_bool
                    else
                      !!carried.try(&.["harvestTools"]?)
                    end
    harvest = requires_tool ? compute_harvest_tools(name, tags, tool_rules, item_ids) : nil

    entry = {} of String => JV
    entry["name"] = name
    entry["hardness"] = hardness
    entry["material"] = material_for_block(name, ordered)
    entry["minStateId"] = state_ids.min
    entry["maxStateId"] = state_ids.max
    entry["states"] = states
    if harvest
      hh = {} of String => JV
      harvest.each { |k, v| hh[k] = v }
      entry["harvestTools"] = hh
    end
    out << entry
  end
  out.sort_by! { |entry| entry["minStateId"].as(Int32) }
  out
end
