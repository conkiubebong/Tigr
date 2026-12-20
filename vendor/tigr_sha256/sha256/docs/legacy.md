# MD5 and SHA-1

**Not for security.** Both are broken against deliberate collisions. Use them only to read old formats and protocols, or for checksums nobody is trying to forge. For anything else use [SHA-2 or SHA-3](README.md).

```tigr
from md5 import md5_hex
from sha1 import new_sha1

def main() -> None:
    print(md5_hex([97, 98, 99]))           # 90015098...
    h = new_sha1()
    h.update([97, 98, 99])
    print(h.hexdigest())                   # a9993e36...

main()
```

Each import has a one-shot function (`md5`, `sha1`), its `_hex` form and a constructor (`new_md5`, `new_sha1`) returning a hasher with the same methods as the [SHA-2 hasher](sha2.md#streaming).
