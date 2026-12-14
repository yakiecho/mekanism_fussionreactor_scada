local AlarmManager = {}
AlarmManager.__index = AlarmManager

function AlarmManager:new(path, repeats, speakerName)
    local selectedSpeaker
    if speakerName and speakerName ~= "" and peripheral.isPresent(speakerName) then
        local ok, wrapped = pcall(peripheral.wrap, speakerName)
        if ok then selectedSpeaker = wrapped end
    elseif not speakerName or speakerName == "" then
        selectedSpeaker = peripheral.find("speaker")
    end

    return setmetatable({
        path = path or "SCADA/alarm2.dfpwm",
        repeats = repeats or 2,
        speakerName = speakerName,
        speaker = selectedSpeaker,
        queued = false,
        playing = false,
        lastError = nil,
    }, self)
end

function AlarmManager:isPlaying()
    return self.playing == true
end

function AlarmManager:trigger(reason)
    if self.queued then return false end
    self.queued = true
    os.queueEvent("scada_alarm", tostring(reason or "EMERGENCY"))
    return true
end

function AlarmManager:run()
    while true do
        local _, reason = os.pullEvent("scada_alarm")
        self.lastReason = reason
        if self.speakerName and self.speakerName ~= "" then
            self.speaker = peripheral.isPresent(self.speakerName) and peripheral.wrap(self.speakerName) or nil
        else
            self.speaker = self.speaker or peripheral.find("speaker")
        end
        if not self.speaker then
            self.lastError = "SPEAKER NOT FOUND"
        elseif not fs.exists(self.path) then
            self.lastError = "ALARM FILE NOT FOUND"
        else
            local ok, decoderLib = pcall(require, "cc.audio.dfpwm")
            if not ok then
                self.lastError = tostring(decoderLib)
            else
                self.playing = true
                self.lastError = nil
                local success, err = pcall(function()
                    for _ = 1, self.repeats do
                        local file = fs.open(self.path, "rb")
                        if not file then error("Cannot open alarm file") end
                        local decoder = decoderLib.make_decoder()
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
                    os.pullEvent("speaker_audio_empty")
                end)
                if not success then self.lastError = tostring(err) end
                self.playing = false
            end
        end
        self.queued = false
    end
end

return AlarmManager
