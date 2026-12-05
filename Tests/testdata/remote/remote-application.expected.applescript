property p : application "Finder" of machine "eppc://example.invalid"

on t(a, m)
    set r to application "My App" of machine "eppc://user:pwd@example.invalid:3031"
    set s to {application "Café %41 #1?x" of machine "eppc://example.invalid/Other", 1}
    set u to application "Finder" of machine m
    set v to application a of machine "eppc://example.invalid" of me
    return {r, s, u, v, name of application "der" of machine "eppc://example.invalid/Fin"}
end t
