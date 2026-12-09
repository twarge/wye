#!/bin/zsh
# Builds "orchard", the demo repository Wye's screenshots show, from nothing.
#
# Every commit has a fixed author, committer and date, and git reads no
# configuration of the user's, so two runs make the same commit hashes and
# the screenshots come out the same each time.
#
#   make-orchard.sh <folder>     creates <folder>/orchard (replacing it)
set -euo pipefail

parent=${1:?usage: make-orchard.sh <folder>}
mkdir -p "$parent"
repo="$parent/orchard"
origin="$parent/.orchard-origin.git"
rm -rf "$repo" "$origin"

# Nothing of the user's: no global or system config, hooks, signing or editor.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
export GIT_EDITOR=true TZ=America/New_York LC_ALL=C

ada=("Ada Pine" "ada@example.com")
rowan=("Rowan Ash" "rowan@example.com")

g() { git -C "$repo" -c commit.gpgsign=false -c tag.gpgsign=false -c core.hooksPath=/dev/null "$@"; }

# when "<ISO date>" [ada|rowan]: sets the author, committer and date for what follows.
when() {
    local who=${2:-ada}
    local -a person
    if [[ $who == rowan ]]; then person=("${rowan[@]}"); else person=("${ada[@]}"); fi
    export GIT_AUTHOR_NAME=$person[1] GIT_AUTHOR_EMAIL=$person[2]
    export GIT_COMMITTER_NAME=$ada[1] GIT_COMMITTER_EMAIL=$ada[2]
    export GIT_AUTHOR_DATE=$1 GIT_COMMITTER_DATE=$1
}

commit() { g add -A && g commit -q -m "$1" ${2:+-m "$2"}; }
merge() { g merge -q --no-ff -m "Merge branch '$1'" "$1"; }
write() { mkdir -p "$repo/${1:h}"; cat > "$repo/$1"; }

git init -q -b main "$repo"

# --- August: the package, a license, the first types --------------------------
when 2026-08-04T09:12:00-04:00
write Package.swift <<'EOF'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Orchard",
    products: [.library(name: "Orchard", targets: ["Orchard"])],
    targets: [
        .target(name: "Orchard"),
        .testTarget(name: "OrchardTests", dependencies: ["Orchard"]),
    ]
)
EOF
write README.md <<'EOF'
# Orchard

Keeps track of the trees in an orchard: where each was planted, how old it
is, and when it should bear fruit.
EOF
commit "Start the orchard"

when 2026-08-05T16:40:00-04:00
write LICENSE <<'EOF'
Copyright 2026 Ada Pine

Licensed under the Apache License, Version 2.0.
EOF
commit "Add a license"

when 2026-08-11T10:03:00-04:00
write Sources/Orchard/Tree.swift <<'EOF'
import Foundation

/// One tree, and the year it went into the ground.
public struct Tree: Hashable, Sendable {
    public var variety: String
    public var plantedYear: Int

    public init(variety: String, plantedYear: Int) {
        self.variety = variety
        self.plantedYear = plantedYear
    }

    /// How many seasons the tree has seen.
    public func age(in year: Int) -> Int {
        max(0, year - plantedYear)
    }
}
EOF
commit "A tree knows its age"
g tag v0.1.0

when 2026-08-19T14:22:00-04:00
write Sources/Orchard/Row.swift <<'EOF'
/// A row of trees.
struct Row {
    var trees: [Tree] = []

    mutating func plant(_ tree: Tree) {
        trees.append(tree)
    }
}
EOF
commit "Rows hold the trees planted in them"

# --- September: pruning, on a branch -----------------------------------------
g switch -q -c feature/pruning
when 2026-09-02T11:30:00-04:00 rowan
write Sources/Orchard/Pruning.swift <<'EOF'
/// When and how hard to cut.
public enum Pruning: Sendable {
    /// The first three years: shape the tree, keep the leader.
    case formative
    /// Every winter after that: thin the crown, take out crossing wood.
    case maintenance

    public static func kind(forAge age: Int) -> Pruning {
        age < 3 ? .formative : .maintenance
    }
}
EOF
commit "Young trees are shaped, not cut"
when 2026-09-09T15:05:00-04:00 rowan
write Sources/Orchard/Pruning.swift <<'EOF'
/// When and how hard to cut.
public enum Pruning: Sendable {
    /// The first three years: shape the tree, keep the leader.
    case formative
    /// Every winter after that: thin the crown, take out crossing wood.
    case maintenance

    public static func kind(forAge age: Int) -> Pruning {
        age < 3 ? .formative : .maintenance
    }

    /// Late winter, before the buds break.
    public static let months = 2...3
}
EOF
commit "Prune in late winter"
g switch -q main
when 2026-09-14T09:48:00-04:00
merge feature/pruning

# --- October: the harvest, and rootstock --------------------------------------
g switch -q -c feature/harvest
when 2026-10-04T13:17:00-04:00 rowan
write Sources/Orchard/Harvest.swift <<'EOF'
/// What a row gives in a year.
struct Harvest {
    var row: Row
    var year: Int

    /// The trees old enough to bear.
    var bearing: [Tree] {
        row.trees.filter { $0.age(in: year) >= 3 }
    }
}
EOF
commit "Rows list the trees old enough to bear"
g switch -q main
when 2026-10-20T10:26:00-04:00
write Sources/Orchard/Tree.swift <<'EOF'
import Foundation

/// One tree, the rootstock it grows on, and the year it went into the ground.
public struct Tree: Hashable, Sendable {
    public var variety: String
    public var rootstock: String
    public var plantedYear: Int

    public init(variety: String, rootstock: String = "M.26", plantedYear: Int) {
        self.variety = variety
        self.rootstock = rootstock
        self.plantedYear = plantedYear
    }

    /// How many seasons the tree has seen.
    public func age(in year: Int) -> Int {
        max(0, year - plantedYear)
    }
}
EOF
commit "Trees record their rootstock"
g tag v0.2.0
when 2026-10-22T17:02:00-04:00
merge feature/harvest

# --- November: spacing, mulch, irrigation, grafts -----------------------------
when 2026-11-05T09:31:00-05:00
write Sources/Orchard/Row.swift <<'EOF'
/// A row of trees.
struct Row {
    var trees: [Tree] = []
    var spacing: Double = 4.5

    mutating func plant(_ tree: Tree) {
        trees.append(tree)
    }
}
EOF
commit "Rows have a spacing between trees"
when 2026-11-06T11:12:00-05:00
cat >> "$repo/README.md" <<'EOF'

Rows are planted 4.5 metres apart unless a row says otherwise.
EOF
commit "Staged work from the shell"

# Three branches from the same commit, worked on side by side.
base=$(g rev-parse HEAD)
g switch -q -c mulch
when 2026-11-07T10:00:00-05:00 rowan
write Sources/Orchard/Mulch.swift <<'EOF'
/// Bark around the base of a young tree, kept off the trunk.
struct Mulch {
    var depth: Double
}
EOF
commit "Mulch young trees"
when 2026-11-08T09:20:00-05:00 rowan
write Sources/Orchard/Mulch.swift <<'EOF'
/// Bark around the base of a young tree, kept off the trunk.
struct Mulch {
    /// Centimetres; 5 to 8 keeps the weeds down without smothering roots.
    var depth: Double

    var isEnough: Bool { (5...8).contains(depth) }
}
EOF
commit "Measure mulch depth"

g switch -q -c irrigate "$base"
when 2026-11-09T08:55:00-05:00 rowan
write Sources/Orchard/Irrigation.swift <<'EOF'
/// A drip line laid along a row, one emitter per tree.
struct DripLine {
    var row: Row
    var litresPerHour: Double = 2

    var emitters: Int { row.trees.count }
}
EOF
commit "Lay drip lines along rows"

g switch -q -c graft "$base"
when 2026-11-10T09:05:00-05:00 rowan
write Sources/Orchard/Graft.swift <<'EOF'
/// A scion of one variety joined to a rootstock.
struct Graft {
    var scion: String
    var rootstock: String
}
EOF
commit "Graft scions onto rootstock"
when 2026-11-10T14:40:00-05:00 rowan
write Sources/Orchard/Graft.swift <<'EOF'
/// A scion of one variety joined to a rootstock.
struct Graft {
    var scion: String
    var rootstock: String
    /// Whether the union took. A failed graft is cut back and tried again.
    var hasTaken = true
}
EOF
commit "Flag failed grafts"

g switch -q main
when 2026-11-10T15:00:00-05:00
merge mulch
when 2026-11-10T16:30:00-05:00
merge irrigate
when 2026-11-11T09:10:00-05:00
merge graft

when 2026-11-11T09:40:00-05:00
write Sources/Orchard/Graft.swift <<'EOF'
import Foundation

/// A scion of one variety joined to a rootstock.
struct Graft {
    var scion: String
    var rootstock: String
    var date: Date
    /// Whether the union took. A failed graft is cut back and tried again.
    var hasTaken = true
}
EOF
commit "Record the graft date"
g tag v0.3.0

when 2026-11-11T10:02:00-05:00 rowan
write Sources/Orchard/Canopy.swift <<'EOF'
/// How the leaves of a row are drawn, from above.
struct CanopyView {
    var row: Row
    var leafSize: Double = 12
    var alignment: Alignment = .center

    enum Alignment { case leading, center, trailing }
}
EOF
commit "Align leaves in the canopy view"

# Origin has everything up to here; the last commit is not pushed yet.
git init -q --bare -b main "$origin"
g remote add origin "$origin"
g push -q origin main feature/pruning feature/harvest
g fetch -q origin
g branch -q -u origin/main main

when 2026-11-11T10:15:00-05:00
write Sources/Orchard/Row.swift <<'EOF'
/// A row of trees, planted at an even spacing.
struct Row {
    var trees: [Tree] = []
    /// Metres between one trunk and the next.
    var spacing: Double = 4.5

    /// How long the row is, trunk to trunk.
    var length: Double {
        Double(max(trees.count - 1, 0)) * spacing
    }

    mutating func plant(_ tree: Tree) {
        trees.append(tree)
    }

    /// The trees old enough to bear fruit this season.
    func bearing(in year: Int) -> [Tree] {
        trees.filter { year - $0.plantedYear >= 3 }
    }
}
EOF
commit "Rows know their length and which trees bear" \
    "A row measures itself from its spacing, and picks out the trees planted at least three seasons ago."

# The remote reads as a hosted one; nothing fetches from it while the
# screenshots are taken (background fetch is off by default).
g remote set-url origin https://example.com/ada/orchard.git
rm -rf "$origin"
g gc -q --prune=now

# A stash, and two changes in the working copy.
when 2026-11-11T11:00:00-05:00
cat >> "$repo/Sources/Orchard/Tree.swift" <<'EOF'

extension Tree {
    /// Apples on M.26 bear in their third year; on seedling stock, their sixth.
    var firstHarvestAge: Int { rootstock == "M.26" ? 3 : 6 }
}
EOF
g stash push -q -m "First harvest by rootstock"
cat >> "$repo/README.md" <<'EOF'

Grafts are recorded with the date they were made, so a failed one can be
tried again the next spring.
EOF
write Sources/Orchard/Season.swift <<'EOF'
/// The four seasons of the orchard year.
enum Season: CaseIterable {
    case dormant, blossom, growing, harvest
}
EOF

echo "orchard: $(g rev-list --count HEAD) commits, HEAD $(g rev-parse --short HEAD)"
