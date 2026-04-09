--[[
  glb_parser.lua - Pure Lua 5.4 GLB (Binary glTF) Parser

  Usage:
    local glb = require("glb_parser")
    local model = glb.parse("path/to/model.glb")
    print(model.json)  -- JSON metadata string
    print(#model.bin)  -- binary buffer size

    -- Extract vertex positions (requires dkjson or cjson)
    local verts = glb.extract_vertices(model)
    for i, v in ipairs(verts) do
      print(v.x, v.y, v.z)
    end
]]

local glb = {}

--- Parse a .glb file into its JSON and binary chunks
--- @param filepath string Path to the .glb file
--- @return table {version, total_length, json, bin}
function glb.parse(filepath)
    local f = assert(io.open(filepath, "rb"), "Cannot open file: " .. filepath)
    local data = f:read("*a")
    f:close()

    assert(#data >= 12, "File too small to be a valid GLB")

    -- Header: magic(4) + version(4) + length(4)
    local magic, version, total_length = string.unpack("<c4I4I4", data)
    assert(magic == "glTF", "Not a GLB file (magic mismatch): " .. filepath)
    assert(version == 2, "Only glTF 2.0 supported, got version " .. version)

    local result = {
        version = version,
        total_length = total_length,
        json = nil,
        bin = nil,
    }

    -- Parse chunks sequentially
    local offset = 13  -- 1-based, after 12-byte header
    while offset + 7 <= #data do
        local chunk_length, chunk_type = string.unpack("<I4c4", data, offset)
        local chunk_start = offset + 8

        if chunk_start + chunk_length - 1 > #data then
            break  -- incomplete chunk
        end

        local chunk_data = data:sub(chunk_start, chunk_start + chunk_length - 1)

        if chunk_type == "JSON" then
            result.json = chunk_data
        elseif chunk_type == "BIN\0" then
            result.bin = chunk_data
        end

        offset = chunk_start + chunk_length
    end

    return result
end

--- Extract vertex positions from parsed GLB data
--- Requires a JSON library (dkjson, cjson, etc.)
--- @param parsed table Output from glb.parse()
--- @return table List of {x=number, y=number, z=number}
function glb.extract_vertices(parsed)
    if not parsed.json or not parsed.bin then
        return {}
    end

    -- Try loading JSON library
    local ok, json_lib = pcall(require, "dkjson")
    if not ok then
        ok, json_lib = pcall(require, "cjson")
    end
    if not ok then
        error("No JSON library found. Install dkjson: luarocks install dkjson")
    end

    local gltf = json_lib.decode(parsed.json)
    if not gltf then return {} end

    local vertices = {}

    for _, mesh in ipairs(gltf.meshes or {}) do
        for _, primitive in ipairs(mesh.primitives or {}) do
            local pos_idx = primitive.attributes and primitive.attributes.POSITION
            if pos_idx ~= nil then
                -- glTF uses 0-based indexing, Lua uses 1-based
                local accessor = gltf.accessors[pos_idx + 1]
                if accessor and accessor.bufferView ~= nil then
                    local bv = gltf.bufferViews[accessor.bufferView + 1]
                    local byte_offset = (bv.byteOffset or 0) + (accessor.byteOffset or 0) + 1
                    local stride = bv.byteStride or 12  -- 3 floats * 4 bytes

                    for i = 0, (accessor.count or 0) - 1 do
                        local pos = byte_offset + i * stride
                        if pos + 11 <= #parsed.bin then
                            local x, y, z = string.unpack("<fff", parsed.bin, pos)
                            vertices[#vertices + 1] = {x = x, y = y, z = z}
                        end
                    end
                end
            end
        end
    end

    return vertices
end

--- Extract mesh names from parsed GLB data
--- @param parsed table Output from glb.parse()
--- @return table List of mesh name strings
function glb.list_meshes(parsed)
    if not parsed.json then return {} end

    local ok, json_lib = pcall(require, "dkjson")
    if not ok then ok, json_lib = pcall(require, "cjson") end
    if not ok then return {} end

    local gltf = json_lib.decode(parsed.json)
    if not gltf then return {} end

    local names = {}
    for i, mesh in ipairs(gltf.meshes or {}) do
        names[#names + 1] = mesh.name or ("mesh_" .. i)
    end
    return names
end

--- Get scene info summary
--- @param parsed table Output from glb.parse()
--- @return table {mesh_count, material_count, texture_count, node_count}
function glb.info(parsed)
    if not parsed.json then
        return {mesh_count = 0, material_count = 0, texture_count = 0, node_count = 0}
    end

    local ok, json_lib = pcall(require, "dkjson")
    if not ok then ok, json_lib = pcall(require, "cjson") end
    if not ok then return {} end

    local gltf = json_lib.decode(parsed.json)
    if not gltf then return {} end

    return {
        mesh_count = gltf.meshes and #gltf.meshes or 0,
        material_count = gltf.materials and #gltf.materials or 0,
        texture_count = gltf.textures and #gltf.textures or 0,
        node_count = gltf.nodes and #gltf.nodes or 0,
    }
end

return glb
