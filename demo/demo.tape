# Recording script for the demo GIF. demo/record.sh sets PATH, HOME and JELLYDL_PASSWORD and starts the mock server.
Output docs/demo.gif

Set Shell "bash"
Set FontSize 16
Set Width 1000
Set Height 600
Set TypingSpeed 70ms
Set Padding 12

Hide
Type "jellydl login http://127.0.0.1:8096 demo"
Enter
Sleep 2s
Type "clear"
Enter
Show

Type "jellydl"
Enter
Sleep 3s
Space
Down
Space
Down
Space
Sleep 1s
Enter
Sleep 9s
Type "q"
Sleep 1s

Type "jellydl status"
Enter
Sleep 3s

Type "jellydl search nimbus"
Enter
Sleep 3s
