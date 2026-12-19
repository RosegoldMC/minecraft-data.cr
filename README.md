# minecraft-data.cr

Minecraft game data for Crystal: per-version blocks, items, materials, enchantments,
collision shapes, block outlines, entities, particle registries and translations. It also includes
the generator that produces new versions from a Minecraft jar. This shard owns the growing data so consumers
(e.g. [rosegold.cr](https://github.com/RosegoldMC/rosegold.cr)) don't have to.

It replaces a dependency on PrismarineJS's *published*
[minecraft-data](https://github.com/PrismarineJS/minecraft-data) (which has no 26.x)
with a slim, self-generated schema.

## Usage

```yaml
dependencies:
  minecraft-data:
    github: rosegoldmc/minecraft-data.cr
    version: ~> 0.3.1
```

```crystal
require "minecraft-data"

# Embed one version's data at compile time and parse + derive it:
data = Minecraft::Data.load("26.4.1")
data.blocks                       # Array(Minecraft::Data::Block)
data.block_state_names[8]         # "grass_block[snowy=false]"
data.block_state_collision_shapes # per state: Array of {min_x,min_y,min_z,max_x,max_y,max_z}
data.air_states                   # Set(UInt16)

# Or embed individual files separately:
Array(Minecraft::Data::EntityMetadata).from_json(Minecraft::Data.read_asset("26.4.1/entities.json"))
Hash(String, String).from_json(Minecraft::Data.read_asset("26.4.1/language.json"))
Minecraft::Data::BlockOutlines.from_json(Minecraft::Data.read_asset("26.4.1/blockOutlines.json"))
```

Both macros take string literals (or macro-time string expressions), so only the
versions you reference are embedded into your binary. Shipped versions:
`Minecraft::Data::SHIPPED_VERSIONS` = 1.21.8, 1.21.9, 1.21.11, 26.1, 26.2, 26.3, 26.4, 26.4.1.

## Data schema

One directory per version under `data/<version>/`:

| file | shape | model |
|------|-------|-------|
| `items.json` | `[{id, name, stackSize, maxDurability?, enchantCategories?}]` | `Minecraft::Data::Item` |
| `blocks.json` | `[{name, minStateId, maxStateId, hardness, material, harvestTools?, states:[{name,type,num_values,values?}]}]` | `Minecraft::Data::Block` |
| `blockCollisionShapes.json` | `{blocks:{name->id\|[id...]}, shapes:{id->[[6 floats]...]}}` | `Minecraft::Data::BlockCollisionShapes` |
| `blockOutlines.json` | `{shapes:[[[6 floats]...]], blocks:[[shape_id...]], offsets:[[state_id,max_xz,max_y]], held:[[state_id,item_name,shape_id]]}` | `Minecraft::Data::BlockOutlines` |
| `materials.json` | `{material:{item_id: speed_float}}` (keys MUST match `material` names in blocks.json) | `Minecraft::Data::Material` |
| `enchantments.json` | `[{id, name}]` | `Minecraft::Data::Enchantment` |
| `entities.json` | `[{id, name, width, height, type?, category?}]` | `Minecraft::Data::EntityMetadata` |
| `language.json` | `{translation_key: string}` (en_us) | — |
| `particles.json` | `{schema:1, particles:[{id,name,codec}], position_sources:[{id,name,codec}]}` | `Minecraft::Data::ParticleRegistry` |

`states[].type` is lowercase `"bool"|"enum"|"int"` (Crystal's enum parse is
case-insensitive). Integer `values`, when present, give the actual values in state-ID
order, for example `"1"` through `"8"` for snow layers. Older integer records without
`values` use zero-based indices. `material` is a PrismarineJS-synthesized field, not a Mojang field —
see "Material synthesis" below.

Data files are stored in `tools/scripts/json_writer.cr`'s canonical
one-record-per-line form: the root container's children each get their own line
(and nested containers with ≥ 16 children expand too), no indentation, raw UTF-8
strings, numbers keeping their source form. Diffs between versions stay one line
per record.

## Generating a new version

From `tools/` (needs `just`, `crystal`, `curl`, `git`, `jq`, `unzip`, `sha1sum` or
`shasum`, and Java matching the MC version, 26.4 needs Java 25):

```
just all 26.4
```

which chains three stages:

1. `just extract 26.4` — `scripts/extract.sh` downloads server+client jars from
   Mojang's piston meta (checking their SHA-1s), runs vanilla `--reports`, and pulls block/item tags,
   enchantments, `en_us.json`, and the Mojang-mapped particle registrations into `tools/work/26.4/`.
2. `just transform 26.4` — `scripts/transform.cr` turns `--reports` + jar tags into
   the slim schema. `--carry` (auto-resolved: the previous version in `data/`) supplies
   runtime values not present in `--reports`; `tools/deltas/26.4.json` hand-curates
   blocks/entities new in this version. Writes `data/26.4/`.
3. `just validate 26.4` — `scripts/validate.cr` parses the output through this shard's
   actual models, checks particle registry IDs/codecs, and runs `Minecraft::Data`'s derivations. A green run means the data
   is structurally consumable.

Particle registrations come from the `client<version>` branch of
extremeheat/extracted_minecraft_data, which can lag a release. If it's missing,
extraction stops and names the newest available branch for that version, such as
`26.4-rc-2`. Rerun with `DECOMPILED_FROM=26.4-rc-2 just extract 26.4`; extraction
downloads that version's client jar and uses its branch only if the
`ParticleTypes` and `PositionSourceType` classes are byte-identical in both jars.

To ship a version, also add it to `SHIPPED_VERSIONS` in `src/minecraft-data.cr`, to
`SOURCES` in `tools/block-outlines/generate.py` (server jar SHA-1 from the version
JSON), generate its outlines, and update the version list above. CI validates every
directory in `data/`. A release replaces its prerelease: generate the release first,
so it can carry from the prerelease, then delete `data/<prerelease>/`,
`tools/deltas/<prerelease>.json` and the prerelease's `SOURCES` entry.

### Block outlines

Block outlines come from vanilla `getShape` and are generated separately from
`just all`. Once `blocks.json` and `items.json` are in place, run
`just outlines /path/to/scratch 26.4` from `tools/`. See
[tools/block-outlines](tools/block-outlines/README.md) for prerequisites and checks.

### What each input gives

- `--reports` (`java -DbundlerMainClass=net.minecraft.data.Main -jar server.jar --reports`):
  block states + **state IDs**, item/entity registries (authoritative **numeric IDs**),
  and per-item components (`max_stack_size`, `max_damage`=durability, `tool` rules with
  block-tag refs + speeds).
- jar block tags (`data/minecraft/tags/block/*`): membership for material synthesis +
  harvestTools (recursive `#tag` expansion).
- jar enchantments (`data/minecraft/enchantment/*`): enchantment names; numeric ids are
  assigned in **sorted (alphabetical)** registry order, matching vanilla.
- client jar `assets/minecraft/lang/en_us.json`: `language.json`.
- Mojang-mapped `ParticleTypes.java` and `PositionSourceType.java` from
  [extremeheat/extracted_minecraft_data](https://github.com/extremeheat/extracted_minecraft_data):
  particle and position-source registration order, numeric IDs, and payload codec kind.

`transform.cr` cross-checks generated particle and position-source IDs/names against
the corresponding entries in vanilla `reports/registries.json`. It fails if either
registry is missing or differs, rather than carrying forward a stale mapping.

### Carry-forward + deltas

**Runtime values not in `--reports`** — `hardness` (`block.defaultDestroyTime`),
collision shapes (`BlockState.getCollisionShape`), and entity `width`/`height`
(`EntityType.sized`) — are carried forward from the previous version by block/entity
**NAME** (state IDs shift between versions). Put new or changed values in
`tools/deltas/<version>.json`, verified against vanilla source or runtime data. Explicit
hardness, correct-tool, collision and dimension deltas take precedence over carried
values. The recipes keep extraction files in `tools/work/<version>/`, so each version
has its own cached jars. When calling `extract.sh <version> <work_dir>` directly, use
a separate directory per version. It reuses cached jars and stops if their SHA-1s don't match.

The carry version is the one just before the target in `data/`, with a prerelease
ordered before its release and a snapshot before its prereleases
(`26.5-snapshot-1` < `26.5-pre-1` < `26.5-rc-1` < `26.5`). Entity `type` and
`category` come from `tools/work/<version>/entity-classify.json` when it exists
(`--entity-classify`); it beats carried values. Otherwise the newest earlier `entities.json` in
which every entity has both is passed as `--entity-classify-fallback`, because some versions
(26.1, 26.3) ship without them. A fallback only fills fields still missing, so carried values
win over it. Delta values always win.

`deltas/<version>.json` fields:

- `blocks.<name>.hardness` — from `Blocks.java` `strength(destroy, blast)` (first arg).
- `blocks.<name>.requiresCorrectToolForDrops` — whether `harvestTools` is emitted.
  An empty map means the requirement exists but no item meets it.
- `collisionArchetype.<name>` — an existing block with identical state structure whose
  collision shape this block reuses (e.g. `cinnabar_slab -> stone_slab`,
  `sulfur_spike -> pointed_dripstone`).
- `collisionShapes.<name>` — source-derived collision boxes for each state, used when
  no existing block has the same geometry (for example, 26.3's shelf mushroom).
- `entities.<name>` — overrides for `width`, `height`, `type` or `category`;
  new entities need both dimensions. Dimensions come from the delta or carry data.
  For `type` and `category`, each field comes from the delta, `--entity-classify`,
  carry data, or `--entity-classify-fallback`, in that order. A delta can override
  one field without clearing the other.

### Fabric route (preferred when upstream mappings exist)

[PrismarineJS/minecraft-data-generator](https://github.com/PrismarineJS/minecraft-data-generator)
(the u9g Unimined/Fabric extractor) runs the real game and dumps collision
shapes/hardness/harvestTools/materials authoritatively, removing the carry-forward +
deltas step entirely. It is **currently blocked for 26.x**: Mojang stopped publishing
Mojmap proguard mappings for the 26.x series and Fabric's `intermediary:26.x` is a
broken `0.0.0` placeholder. If either lands, fork the upstream generator (keep it a
proper GitHub fork, don't vendor it) and add a 26.x module — a copy of `mc/1.21.11`
with: `version "26.x"` + Java 25 in its `build.gradle`, fabric-loader >= 0.19.3 in
`settings.gradle`, `JavaLanguageVersion.of(25)` in the buildSrc conventions, and
Gradle >= 9.1 in the wrapper. The generator's Java sources use stable Mojmap API names
unchanged 1.21.11 -> 26.2, so no source edits are expected. Then
`JAVA_HOME=<java25> ./gradlew :mc:26.x:runServer` and feed the output through
`transform.cr` (or consume the verbose output directly).

### Protocol 773 (MC 1.21.9 / 1.21.10) — fast path

Protocol 773 covers 1.21.9 and 1.21.10; PrismarineJS publishes both under `pc/1.21.9`.
The published verbose files are schema-compatible with this shard's models (extra
fields are ignored by `JSON::Serializable`), so `data/1.21.9/` uses them directly:

Run `just extract 1.21.9` from `tools/` first to fetch that version's particle sources.
Then run these commands from the repository root:

```
BASE=https://raw.githubusercontent.com/PrismarineJS/minecraft-data/master/data/pc/1.21.9
for f in items blocks materials enchantments blockCollisionShapes entities language; do
  curl -s "$BASE/$f.json" -o data/1.21.9/$f.json
done
crystal run tools/scripts/particles.cr -- \
  data/1.21.9/particles.json \
  tools/work/1.21.9/decompiled/client/net/minecraft/core/particles/ParticleTypes.java \
  tools/work/1.21.9/decompiled/client/net/minecraft/world/level/gameevent/PositionSourceType.java
crystal run tools/scripts/validate.cr -- 1.21.9
```

## Material synthesis (load-bearing for break-speed math)

`material` and `materials.json` replicate PrismarineJS's `MaterialsDataGenerator`
exactly, derived from block tags + item `tool` component rules:

- Candidate materials, **first match wins** per block: `vine_or_glow_lichen`
  (VINE/GLOW_LICHEN), `coweb` (COBWEB), `leaves` (tag), `wool` (tag), `gourd`
  (MELON/PUMPKIN/JACK_O_LANTERN), `plant` (tag `sword_efficient`), then one material per
  distinct block-tag referenced by any tool's rules (`mineable/pickaxe`,
  `incorrect_for_wooden_tool`, …), then 5 composite materials (`plant;mineable/axe`,
  `gourd;mineable/axe`, `leaves;mineable/hoe`, `leaves;mineable/axe;mineable/hoe`,
  `vine_or_glow_lichen;plant;mineable/axe`) placed first so the most specific wins.
  Fallback `default`.
- `materials.json` speeds: tool name-prefix table (wooden 2, stone 4, iron 6, diamond 8,
  netherite 9, golden 12; else 1.0) + special shears/sword entries (leaves/coweb→shears
  15, vine_or_glow_lichen→shears 2, wool→shears 5; swords→coweb 15, plant/leaves/gourd
  1.5).
- `harvestTools`: for blocks requiring a correct tool, the items whose tool rules make
  them correct, evaluated like vanilla `Tool.isCorrectForDrops` (first matching rule
  decides, `incorrect_for_*` rules exclude lower tiers).
