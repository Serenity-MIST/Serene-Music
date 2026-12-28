# Helping with Serene

Thank you for wanting to help. Ideas, bug reports, themes, plugins and code are all welcome. Please be kind: the [code of conduct](CODE_OF_CONDUCT.md) applies everywhere here.

## Something is broken

Open [an issue](https://github.com/Serenity-MIST/Serene-Music/issues) and say:

- what you did, what happened, and what you expected
- the version of Serene (Settings, About) and your phone or PC
- a picture, if it is something you can see

**Do not post the code of a sent log in an issue.** Anyone with the code can read the log. Say that you have one, and wait until you are asked.

Is it about security? Read [SECURITY.md](SECURITY.md) first.

## An idea

Open an issue and say what you want to do and why, before you build anything big. Serene stays free of ads, trackers and feeds.

## A theme

You need no code for a theme. [How to make a theme](https://github.com/Serenity-MIST/serene-themes/blob/main/MAKING-THEMES.md) explains it step by step.

## A plugin

Read [plugin-sdk/README.md](plugin-sdk/README.md). Sources for paid services, or that get around copy protection, are not accepted.

## Code

1. Fork the repository and make a branch.
2. Set it up as in [Build it yourself](README.md#build-it-yourself). The app is in `app/` (Flutter), the core in `core/` (Rust).
3. Keep one change to one pull request, with a test for it.
4. Check it before you send it:

```sh
cd app && flutter analyze && flutter test
cd core && cargo fmt --all --check && cargo clippy --all-targets -- -D warnings && cargo test
cd plugin-sdk && npm test
```

5. Name commits like `fix(player): the queue keeps its place`, in plain words and British spelling. The start is `feat`, `fix`, `perf`, `docs` or `chore`.
6. In the pull request, say what changes for the person using Serene.

Only send what you made yourself or may share. What you send is under the same [MIT licence](LICENSE) as the rest.
