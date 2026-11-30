# Saving and reopening a VMD scene

```mermaid
sequenceDiagram
    actor User
    participant S as Save command
    participant V as VMD
    participant M as ViewMaster
    participant D as Filesystem
    participant L as Load command
    participant A as Active configuration

    User->>S: portable_save directory
    S->>D: Check destination
    opt Saved ViewMaster views requested
        S->>M: Read selected view records
    end
    S->>V: Capture scene and resolve selected frames
    S->>D: Lock destination and create staging directory
    S->>D: Write molecular data, views, and loader
    opt -validate on
        S->>V: Read back staged trajectories and check coordinates
    end
    S->>D: Recheck destination, publish directory, release lock
    S-->>User: Save result and any warnings

    User->>L: portable_load directory
    L->>D: Read and validate configuration records
    L->>V: Check visual compatibility
    loop Each saved molecule
        L->>V: Create molecule using optional topology
        opt Molecule has atoms
            L->>V: Load trajectory and restore molecular data
        end
    end
    L->>V: Apply shared settings, selected view, graphics, and labels
    L->>A: Register views and their loaded molecule IDs
    L-->>User: Load result and any warnings

    opt Switch views later
        User->>L: portable_load -view viewID
        L->>A: Look up saved view and molecule IDs
        A->>V: Apply view to the loaded molecules
        L-->>User: View switch result
    end
```
