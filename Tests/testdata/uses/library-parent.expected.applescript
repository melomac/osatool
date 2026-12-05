use tools : script "Lib2"
property parent : tools

script s
    property parent : tools

    on f(x)
        return helper(x)
    end f
end script

return helper(1)
