# Code style

- Keep related lines of code together. Leave one blank line when moving to a different step or responsibility.

# Model colors

- When creating any model, start with the [shared project palette](assets/palette.toml). Choose swatches that suit the model's materials and lighting. Add any new colors the model requires to the same palette as named swatches under the appropriate material group.

# Voxel models

- Use the MagicaVoxel MCP for all voxel modeling work, including creating, editing, and inspecting `.vox` models.
- Store multipart voxel models as kits of separate parts in the `.vox` source file. For a single-piece model, store the complete piece in the `.vox` file.
- Every voxel must measure `0.25` Godot units along each axis in world space across all assets and instances. Export, import, and node scales may vary as long as their combined effect preserves those dimensions. Change an asset's overall dimensions by editing its voxels at the project-wide voxel size.
- Export the `.vox` source to `.glb`. In Godot's Advanced Import Settings, enable **Save to File** for each mesh and point it to a `.res` path in the asset's `meshes/` folder. Reimport the GLB to create or update the mesh resources. Agents must not generate mesh `.res` files manually or through custom scripts.
- Deliver the finished model as a Godot scene assembled from those mesh resources.
- Keep Godot's 3D translation snap enabled at `0.125` units on all axes and align voxel model placement to that grid.
- If the model needs collision, use trimesh collision by default. Choose a different collision shape when the model's behavior requires it.
- Group all collision shapes for the model under a single dedicated `Collision` node in the finished scene.
- After assembly, inspect the scene in Godot from multiple angles and distances for z-fighting, especially where parts overlap or meet. Fix any z-fighting before delivering the model.
