local AlarmManager = {}
AlarmManager.__index = AlarmManager

function AlarmManager:new(path, repeats)
    return setmetatable({
        path = path or "SCADA/alarm2.dfpwm",
        repeats = repeats or 2,
        speaker = peripheral.find("speaker"),
        decoder = nil,
        queued = false
    }, self)
end

function AlarmManager:trigger(reason)
    if self.queued then return end
    self.queued = true
    os.queueEvent("scada_alarm", tostring(reason or "EMERGENCY"))
end

function AlarmManager:run()
    while true do
        os.pullEvent("scada_alarm")
        if self.speaker and fs.exists(self.path) then
            local ok, decoderLib = pcall(require, "cc.audio.dfpwm")
            if ok then
                local decoder = decoderLib.make_decoder()
                for _ = 1, self.repeats do
                    local file = fs.open(self.path, "rb")
                    if not file then break end
                    while true do
                        local chunk = file.read(16 * 1024)
                        if not chunk then break end
                        local audio = decoder(chunk)
                        while not self.speaker.playAudio(audio) do
                            os.pullEvent("speaker_audio_empty")
                        end
                    end
                    file.close()
                end
            end
        end
        self.queued = false
    end
end

return AlarmManager
