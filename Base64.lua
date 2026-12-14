local Base64 = {}
Base64.__index = Base64

function Base64:new(codec)
    assert(type(codec) == "table", "Base64 codec is required")
    assert(type(codec.encode) == "function", "Missing encode function")
    assert(type(codec.decode) == "function", "Missing decode function")

    return setmetatable({
        codec = codec
    }, self)
end

function Base64:encodeBase64(value)
    local serialized = textutils.serialize(value)
    return self.codec.encode(serialized)
end

function Base64:decodeBase64(value)
    local decoded = self.codec.decode(value)
    return textutils.unserialize(decoded)
end

return Base64