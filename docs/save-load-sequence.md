# Saving and reopening a VMD scene

## Ownership boundaries

```mermaid
flowchart LR
    subgraph VM["ViewMaster 2.6"]
        Menu["File menu"]
        Views["Editable views and notes"]
    end
    subgraph PS["Portable Save"]
        Dialog["Save and Load windows"]
        Adapter["ViewMaster adapter"]
        Plan["Save planner"]
        Format["Bundle reader and writer"]
        Loader["Scene restoration"]
        Dialog -->|Preview and save options| Plan
        Format -->|Bundle preview| Dialog
        Adapter -->|Captured views| Plan
        Plan -->|Planned frames and views| Format
        Format -->|Validated scene| Loader
        Loader -->|Optional editable view restoration| Adapter
    end
    Runtime["VMD runtime"]
    Bundle["Bundle on disk"]
    Menu -->|Open window| Dialog
    Adapter <-->|Reads and writes ViewMaster 2.6 internals| Views
    Runtime -->|Capture live scene| Plan
    Loader -->|Restore scene| Runtime
    Format <-->|Read and write scene data| Bundle

    classDef viewmaster fill:#f3e8ff,stroke:#7e22ce,color:#3b0764
    classDef portable fill:#dbeafe,stroke:#2563eb,color:#172554
    classDef external fill:#f1f5f9,stroke:#64748b,color:#0f172a
    class Menu,Views viewmaster
    class Dialog,Adapter,Plan,Format,Loader portable
    class Runtime,Bundle external
    style VM fill:#faf5ff,stroke:#7e22ce,stroke-width:2px
    style PS fill:#eff6ff,stroke:#2563eb,stroke-width:2px
```

Purple marks ViewMaster, blue marks Portable Save, and gray marks the VMD runtime and the bundle on disk.

## Save and load sequence

```mermaid
sequenceDiagram
    actor User
    participant S as Save command
    participant V as VMD
    participant M as ViewMaster
    participant D as Filesystem
    participant L as Load command
    participant A as Active scene

    User->>S: portable_save directory
    S->>D: Lock and check destination
    opt Saved ViewMaster views requested
        S->>M: Read selected view records
    end
    S->>V: Capture scene and resolve selected frames
    S->>D: Create staging directory
    S->>D: Write molecular data, views, and loader
    opt -validate on
        S->>V: Read back staged trajectories and check coordinates
    end
    S->>D: Recheck destination, publish directory, release lock
    S-->>User: Save result and any warnings

    User->>L: portable_load directory
    L->>D: Read and validate bundle records
    L->>V: Check visual compatibility
    loop Each saved molecule
        L->>V: Create molecule using optional topology
        opt Molecule has atoms
            L->>V: Load trajectory and restore molecular data
        end
    end
    L->>V: Apply shared settings, selected view, graphics, and labels
    opt ViewMaster restoration enabled
        L->>M: Recreate editable views through the ViewMaster adapter
    end
    L->>A: Register views and their loaded molecule IDs
    L-->>User: Load result and any warnings

    opt Switch views later
        User->>L: portable_load -view viewID
        L->>A: Look up saved view and molecule IDs
        A->>V: Apply view to the loaded molecules
        L-->>User: View switch result
    end
```
