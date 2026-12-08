def build_entities(registries : JSON::Any, carry_by_name : Hash(String, JSON::Any),
                   deltas : JSON::Any, classify : Hash(String, JSON::Any),
                   classify_fallback : Hash(String, JSON::Any) = {} of String => JSON::Any) : Array(JV)
  ids = id_map(registries, "minecraft:entity_type")
  delta_entities = deltas["entities"]?
  out = [] of JV
  ids.to_a.sort_by { |(_, eid)| eid }.each do |(name, eid)|
    carried = carry_by_name[name]?
    delta = delta_entities.try(&.[name]?)
    classification = classify[name]?
    fallback = classify_fallback[name]?

    entry = {} of String => JV
    entry["id"] = eid
    entry["name"] = name
    {"width", "height"}.each do |field|
      entry[field] = delta.try(&.[field]?) || carried.try(&.[field]?) ||
                     raise "no dimensions for entity '#{name}': add #{field} to deltas.entities"
    end
    {"type", "category"}.each do |field|
      if value = delta.try(&.[field]?) || classification.try(&.[field]?) || carried.try(&.[field]?) ||
                 fallback.try(&.[field]?)
        entry[field] = value
      end
    end
    out << entry
  end
  out
end
