# PostgreSQL for Espuki

A library that connects Espuki programs to PostgreSQL. It speaks the protocol of the server itself, in Espuki code, on
the basic operations of the language for connections. It needs no `libpq` and no other library.

It works with the PostgreSQL versions that have the login SCRAM-SHA-256 (10 and later). The tests ran with version 18.7.

## Use

Copy the library into a project with `espuki library add <folder> postgresql <address of this repository> <commit>`.
Then a program imports it:

```text
import "postgresql:postgresql.espuki".

Struct [$id Integer, $fullName U8String, $score Float64?] → Player.

core {players from Integer $lowest} Statement {
  statement "select id, full_name, score from players where id >= $lowest order by id" with [$lowest lowest]
}.

shell {players on PostgresqlConnection $database} (PostgresqlResult of (List of Player)) {
  read Player rows of (players from 10) from database
}.
```

`with postgresql access for T run {_ → database. ...}` connects, runs the block with the connection and closes it, also
when the block throws or something cancels it. `access to "shop" as "app" at "db.example.com"` makes the access, and
`access with [$password ..., $limit ...]` changes it.

| Operation | What it gives |
|---|---|
| `read T rows of statement from database` | the rows, each one as a struct `T` |
| `execute statement on database` | how many rows changed |
| `transaction on database for T run {_ → work. ...}` | what the block gives, after `commit` |
| `with postgresql pool of 10 connections to access for T run {_ → pool. ...}` | what the block gives, after every connection closed |
| `on pool for T run {_ → database. ...}` | what the block gives, with a connection that nobody else uses meanwhile |
| `message of problem` | a problem in one line |

Each operation gives `$succeeded` with its value or `$failed` with a `PostgresqlProblem`, so a program handles both.

Async blocks can share a pool. A block waits when the others use every connection. The next block finds a clean session, without
an open transaction, temporary tables or changed settings. A connection that failed never comes back.

## What the compiler checks

- The text of a statement is a constant of the program. Data can only be one of its values, which travel apart from the
  text, so nobody can change a statement through data.
- Each `$name` in the text has a value, and each value has its `$name`.
- The connection does not leave its block, and two async blocks cannot use it at the same time.

While the program runs, each column must fit the type of its field. A null only fits an optional type, and a missing or
extra column is a problem that names the columns.

| PostgreSQL | Espuki |
|---|---|
| `boolean` | `Boolean` |
| `smallint`, `integer`, `bigint` | `Integer`, `NaturalNumber`, a bounded integer or `LargeInteger` |
| `real`, `double precision` | `Float64` |
| any type, as text | `U8String` |

The column of `$createdAt` is `created_at`.

## Problems

A problem of the server has every field that it sent: the code (SQLSTATE), the message, the detail, the hint, the place in the statement,
the table, the column, the constraint and the rest. `message of problem` leaves out the ones that can quote data of the
database, so a program chooses whether to print them.

The server stops a statement after 3 minutes, or after the `$limit` of the access. If no answer comes 5 seconds after
that, the program closes the connection and gives `$late`.

When a statement of a transaction fails and the program goes on, the server undoes the whole transaction at the end. The result is
then `$rolledBack`, and never a success.

## Security

- With a password, the server must ask for it by SCRAM-SHA-256 and prove that it knows it too. The library does not
  send the password, and does not answer the older logins, which protect it less.
- The connection is encrypted, and the certificate of the server must be for the name of the host. The system must trust the
  authority that signed it, or `$certificates` gives a file with the authority. The program sends nothing of its own,
  not even the user, before that.
- `$groups` limits the groups of the key exchange, for example to `X25519MLKEM768`, which also protects against future quantum
  computers. The program checks the group before the login.
- `access with [$encryption (PostgresqlEncryption [$none (nothing)])]` turns all of this off. Others on the network can
  then read and change the statements and the rows, so use it only for a server on the same machine or on a network of your own.
- Only native programs (`espuki build`) can encrypt. `espuki run` gives a problem instead.

## Tests

`tests/run.sh <espuki> <IP address>` builds the tests and compares what they print with `tests/expected`. They need a test
server whose user `postgres` has the password `only-for-tests`, and they only make temporary tables.

## Not done yet

Queries made with functions, migrations, bulk copies, a time limit for each
statement, and columns of the types `numeric` (as `Decimal`), arrays, dates and enums, which a program reads and writes as text.
