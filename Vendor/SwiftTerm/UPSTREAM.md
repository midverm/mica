SwiftTerm by Miguel de Icaza and contributors, MIT license.
https://github.com/migueldeicaza/SwiftTerm
Pinned revision: ba62617605c2354a371cdab7afaa86eb4908a006

Sources and the build-info plugin are vendored unchanged. Package.swift is
reduced to the native macOS library and its build-info generator, removing
documentation, command-line tools, tests, and non-Apple codec dependencies.
The native graphics implementation uses Apple's system frameworks.
