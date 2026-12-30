# Zeus for VS Code

Errors while you write, completion, types, definitions, renaming and
formatting for `.zs` files. All of it comes from `zeus lsp`, the compiler
itself, so [install Zeus](https://zeus.solisoft.net/docs) 0.7 or later first.

The extension looks for `zeus` on the PATH, then in `~/.local/bin` and
`~/.cargo/bin`. The setting `zeus.path` names another one.

To build it from this folder:

```bash
npm install
npm run package
code --install-extension zeus-language-1.1.0.vsix
```

The server only reads your files. It never runs your programs.
