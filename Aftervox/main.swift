import Foundation

let cases: [(String, Voice)] = [
  ("Aftervox play song", .resume), ("After Vox STOP!", .stop), ("Aftervox skip", .skip),
  ("Aftervox previous", .previous), ("Aftervox play", .resume), ("Aftervox", .wake),
  ("skip", .ignore), ("some words aftervox skip", .ignore),
  ("Aftervox play Blue by Kai", .title("blue by kai")), ("Aftervox I don't know", .unclear),
  ("Aftervox skip song", .skip), ("आफ्टर वॉक्स स्टॉप", .stop),
]
for (s, e) in cases { precondition(Voice.parse(s) == e, s) }
precondition(Voice.parse("previous", armed: true) == .previous)
let a = Song(["id": "abcdefghijk", "title": "Blue", "artist": "Kai", "duration": 120])!
let b = Song(["id": "12345678901", "title": "Blue", "artist": "Lee", "duration": 100])!
precondition(Voice.matches("Blue", in: [a, b]).count == 2)
precondition(Voice.matches("Blu", in: [a]).isEmpty)
precondition(Voice.matches("Blue by Kai", in: [a, a, b]) == [a])
var library = CollectionState()
library.queue = [a, b]
library.index = 1
library.remove(0)
precondition(library.current == b)
library.shelf.playlists = [Mix(name: "Road", tracks: [a, b])]
let restored = try JSONDecoder().decode(CollectionState.self, from: JSONEncoder().encode(library))
precondition(restored.shelf == library.shelf)
precondition(Shelf.parse(library.shelf.row) == library.shelf)
print("Passed command, wake, exact song, ambiguity, queue, storage and library payload checks")
precondition(a.stream.contains("audio=aac"))
precondition(Voice.parse("Aftervox play song!") == Voice.resume)
precondition(Voice.parse("please play blue") == Voice.ignore)
precondition(Voice.parse("after vox please play Blue", armed: true) == Voice.title("blue"))

precondition(Voice.verified("Aftervox continue", confidence: [0.91, 0.92]) == .resume)
precondition(Voice.verified("continue", confidence: [0.97], armed: true) == .resume)
precondition(Voice.verified("continue", confidence: [0.97]) == .ignore)
precondition(Voice.verified("Aftervox stop", confidence: [0.42, 1]) == .ignore)
precondition(Voice.verified("Aftervox skip", confidence: [1, 0]) == .ignore)
precondition(Voice.verified("Aftervox", confidence: []) == .ignore)
precondition(Voice.verified("After box continue", confidence: [1, 1, 1]) == .ignore)
precondition(Voice.verified("we said aftervox stop", confidence: [1, 1, 1, 1]) == .ignore)
print("Passed continue, false wake and word confidence checks")
