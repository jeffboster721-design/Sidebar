# Sidebar

An iPhone app that looks like Messages. You talk to the **chair** (Claude,
unless you pick another in Settings). The chair takes your question to Claude, ChatGPT, Gemini and Grok.
They debate in the background for up to 2½ minutes. Meanwhile four stick figures act it out,
and then the chair sends the **Council's Answer**. Tap "See what each AI said" under it for the separate answers.
If someone still disagrees, that AI's view follows as an **Outlier**.

<p>
  <img src="docs/debate.png" width="300" alt="Four stick figures debate around a table while the council works on a question">
  <img src="docs/answer.png" width="300" alt="The council's shared answer in a green bubble">
</p>

You bring your own API keys. One question takes about 9 to 17 AI requests, billed to your accounts.
Settings → API costs shows an estimate in dollars for each company. The prices are in `Core/Sources/CouncilCore/Usage.swift`.

## Run it

1. Open `Sidebar.xcodeproj` in Xcode (iOS 17 or later).
2. Next to `Config.xcconfig`, create a file called `Local.xcconfig` with your own values. Git ignores it.
   ```
   PRODUCT_BUNDLE_IDENTIFIER = com.yourname.sidebar
   DEVELOPMENT_TEAM = YOURTEAMID
   ```
3. Choose your iPhone or a simulator and press Run.
4. The app walks you through choosing a chair, adding API keys, giving permission, and Google Drive.
   Settings → How to set up explains how to get a key from each company, with links.

## Turn on Google Drive (optional)

The Drive access you gave Claude in the Claude app does not carry over to other apps, so this app needs its own sign-in.
You do this once, at https://console.cloud.google.com:

1. Create a project, then enable the **Google Drive**, **Docs**, **Sheets** and **Slides** APIs.
2. Set up the OAuth consent screen (Google Auth Platform) as External, and add your own Google address as a test user.
3. Create an OAuth client of type **iOS** with the same bundle identifier you set in Xcode.
4. Add it to `Local.xcconfig` as `GOOGLE_CLIENT_ID = ...` and run the app again.

While the Google project is in "Testing", Google ends each sign-in after 7 days and you connect again. Reading or editing
a whole Drive is a restricted permission, so Google must review the app before the public can use that part.

The chair can search and read, create Google Docs, Sheets, Slides, PDFs and folders, edit Docs and Sheets, and move files into folders. Every change needs your OK in the chat.
It cannot delete files, change sharing, or write on top of an existing PDF. Unless you turn on sharing, the app keeps
what the chair finds in Drive away from the other AIs. Access belongs to one chair: a new chair has to be allowed again.

## How a session works

1. The chair reads your message and takes it to the council. It replies by itself only to small talk, to questions
   about what the council already said, or to ask for a missing detail.
2. Every AI answers alone, from its own stance (optimist, pessimist, and so on).
3. The chair drafts a shared answer. The others vote on that exact text.
4. Objections go into a new draft, up to three drafts or until time runs out.
5. The app shows who agreed. An AI that failed or ran out of time is listed as "no vote", never as agreeing.

## Code

- `Core/`: council logic and API formats. Test with `cd Core && swift test`.
- `App/`: the SwiftUI interface, Keychain and storage.
- API keys stay on the phone, so this suits personal use. Do not ship a build with your own keys inside it.

## License

MIT. See [LICENSE](LICENSE). Sidebar is an independent project, not affiliated with Anthropic, OpenAI, Google or xAI.
