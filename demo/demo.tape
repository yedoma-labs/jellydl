# Recording script for the demo GIF. demo/record.sh sets PATH, HOME and JELLYDL_PASSWORD and starts the mock server.
Output docs/demo.gif

Set Shell "bash"
Set FontSize 16
Set Width 1000
Set Height 640
Set TypingSpeed 70ms
Set Padding 12

Hide
Type "jellydl login http://127.0.0.1:8096 demo"
Enter
Sleep 2s
Type "clear"
Enter
Show

Type "jellydl --version"
Enter
Sleep 3s
Type "clear"
Enter

Type "jellydl"
Enter
Sleep 4s
Down 10
Sleep 500ms
Right
Sleep 1s
Down
Space
Sleep 1s
Down
Space
Sleep 1s
Type "g"
Sleep 1s
Type "y"
Sleep 8s
Type "q"
Sleep 1s
Type "y"
Sleep 1s

Type "jellydl status"
Enter
Sleep 3s
