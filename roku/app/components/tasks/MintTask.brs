sub init()
    m.top.functionName = "work"
end sub

' Some of a source's servers can be dead while others are fine, and each fresh
' session is handed one of them, so up to three sessions.
sub work()
    m.driver = m.top.driver
    m.quitting = false
    for try = 1 to 3
        m.sid = ""
        ' A link on the server being left (StreamTask's `avoid`) is passed
        ' over for another session, unchecked (pickMedia): checking one on a
        ' dead server waits out two 8 s fetches. On 2026-11-07 the first new
        ' link landed on the server that had just died four times in five
        ' hours, and three times that check was most of a 15-23 s spinner.
        ' The last try takes any server.
        m.avoidHost = ""
        if try < 3 then m.avoidHost = m.top.avoid
        m.passedOver = false
        if not openSession() then exit for
        if findPlaylist() then
            if pickMedia() and not quitRequested() then
                if m.top.probe then
                    ok = segmentKeepsUp()
                    closeSession(m.driver, m.sid)
                    if ok then m.top.result = {ok: true} else m.top.result = {}
                else
                    m.top.result = {sid: m.sid, url: m.playlistUrl}
                end if
                return
            end if
            if m.passedOver then
                print logTime(); "[stream] new link is on "; m.avoidHost; " again: trying another"
            else
                print logTime(); "[stream] new link didn't answer: "; Left(m.playlistUrl, 30)
            end if
        end if
        closeSession(m.driver, m.sid)
        if quitRequested() then exit for
    end for
    m.top.result = {}
end sub

' The stream back, for the probe: its newest segment, timed, must come faster
' than it plays. A working playlist alone isn't enough: on 2026-11-30 (22:54)
' the HD feed was offered back with its CDN still crawling (every segment
' slower than real time, on every server), the user took it, and it spun
' 3.5 min through three reconnects back to SD. Anything that can't be timed
' (no playlist, a segment refused: some sources' only fetch through the page)
' doesn't count against it.
function segmentKeepsUp() as Boolean
    text = fetchInPage(m.playlistUrl)
    if text = invalid then return true
    lines = text.Split(Chr(10))
    secs = 0
    uri = ""
    for i = 0 to lines.Count() - 2
        line = lines[i].Trim()
        if Left(line, 8) = "#EXTINF:" then
            nxt = lines[i + 1].Trim()
            if nxt <> "" and Left(nxt, 1) <> "#" then
                secs = Val(Mid(line, 9))
                uri = nxt
            end if
        end if
    end for
    if uri = "" or secs <= 0 then return true
    port = CreateObject("roMessagePort")
    x = CreateObject("roUrlTransfer")
    x.SetUrl(resolve(m.playlistUrl, uri))
    x.SetCertificatesFile("common:/certs/ca-bundle.crt")
    x.InitClientCertificates()
    site = "https://" + hostOf(m.top.embedUrl)
    x.AddHeader("Referer", site + "/")
    x.AddHeader("Origin", site)
    x.SetMessagePort(port)
    path = "tmp:/probe.bin"
    t = CreateObject("roTimespan")
    if not x.AsyncGetToFile(path) then return true
    limit = Int(secs * 1000)
    ev = Wait(limit, port)
    ms = t.TotalMilliseconds()
    DeleteFile(path)
    if ev = invalid then
        x.AsyncCancel()
        print logTime(); "[stream] back check: a segment ("; secs; " s) not in after "; ms; " ms: slower than it plays"
        return false
    end if
    if type(ev) <> "roUrlEvent" or ev.GetResponseCode() <> 200 then return true
    print logTime(); "[stream] back check: a segment ("; secs; " s) in "; ms; " ms"
    return true
end function
