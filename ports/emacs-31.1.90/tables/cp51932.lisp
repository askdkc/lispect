(elisp-module 1)
(trivia ";;; cp51932.el -- translation table for CP51932  -*- lexical-binding:t -*-\n;;; Automatically generated from CP932-2BYTE.map\n")
(form "let")
(trivia " ")
open
(form "map")
(trivia "\n       ")
(atom "'(;JISEXT<->UNICODE\n\t (#x2D21 . #x2460)\n\t (#x2D22 . #x2461)\n\t (#x2D23 . #x2462)\n\t (#x2D24 . #x2463)\n\t (#x2D25 . #x2464)\n\t (#x2D26 . #x2465)\n\t (#x2D27 . #x2466)\n\t (#x2D28 . #x2467)\n\t (#x2D29 . #x2468)\n\t (#x2D2A . #x2469)\n\t (#x2D2B . #x246A)\n\t (#x2D2C . #x246B)\n\t (#x2D2D . #x246C)\n\t (#x2D2E . #x246D)\n\t (#x2D2F . #x246E)\n\t (#x2D30 . #x246F)\n\t (#x2D31 . #x2470)\n\t (#x2D32 . #x2471)\n\t (#x2D33 . #x2472)\n\t (#x2D34 . #x2473)\n\t (#x2D35 . #x2160)\n\t (#x2D36 . #x2161)\n\t (#x2D37 . #x2162)\n\t (#x2D38 . #x2163)\n\t (#x2D39 . #x2164)\n\t (#x2D3A . #x2165)\n\t (#x2D3B . #x2166)\n\t (#x2D3C . #x2167)\n\t (#x2D3D . #x2168)\n\t (#x2D3E . #x2169)\n\t (#x2D40 . #x3349)\n\t (#x2D41 . #x3314)\n\t (#x2D42 . #x3322)\n\t (#x2D43 . #x334D)\n\t (#x2D44 . #x3318)\n\t (#x2D45 . #x3327)\n\t (#x2D46 . #x3303)\n\t (#x2D47 . #x3336)\n\t (#x2D48 . #x3351)\n\t (#x2D49 . #x3357)\n\t (#x2D4A . #x330D)\n\t (#x2D4B . #x3326)\n\t (#x2D4C . #x3323)\n\t (#x2D4D . #x332B)\n\t (#x2D4E . #x334A)\n\t (#x2D4F . #x333B)\n\t (#x2D50 . #x339C)\n\t (#x2D51 . #x339D)\n\t (#x2D52 . #x339E)\n\t (#x2D53 . #x338E)\n\t (#x2D54 . #x338F)\n\t (#x2D55 . #x33C4)\n\t (#x2D56 . #x33A1)\n\t (#x2D5F . #x337B)\n\t (#x2D60 . #x301D)\n\t (#x2D61 . #x301F)\n\t (#x2D62 . #x2116)\n\t (#x2D63 . #x33CD)\n\t (#x2D64 . #x2121)\n\t (#x2D65 . #x32A4)\n\t (#x2D66 . #x32A5)\n\t (#x2D67 . #x32A6)\n\t (#x2D68 . #x32A7)\n\t (#x2D69 . #x32A8)\n\t (#x2D6A . #x3231)\n\t (#x2D6B . #x3232)\n\t (#x2D6C . #x3239)\n\t (#x2D6D . #x337E)\n\t (#x2D6E . #x337D)\n\t (#x2D6F . #x337C)\n\t (#x2D70 . #x2252)\n\t (#x2D71 . #x2261)\n\t (#x2D72 . #x222B)\n\t (#x2D73 . #x222E)\n\t (#x2D74 . #x2211)\n\t (#x2D75 . #x221A)\n\t (#x2D76 . #x22A5)\n\t (#x2D77 . #x2220)\n\t (#x2D78 . #x221F)\n\t (#x2D79 . #x22BF)\n\t (#x2D7A . #x2235)\n\t (#x2D7B . #x2229)\n\t (#x2D7C . #x222A)\n\t (#x7921 . #x7E8A)\n\t (#x7922 . #x891C)\n\t (#x7923 . #x9348)\n\t (#x7924 . #x9288)\n\t (#x7925 . #x84DC)\n\t (#x7926 . #x4FC9)\n\t (#x7927 . #x70BB)\n\t (#x7928 . #x6631)\n\t (#x7929 . #x68C8)\n\t (#x792A . #x92F9)\n\t (#x792B . #x66FB)\n\t (#x792C . #x5F45)\n\t (#x792D . #x4E28)\n\t (#x792E . #x4EE1)\n\t (#x792F . #x4EFC)\n\t (#x7930 . #x4F00)\n\t (#x7931 . #x4F03)\n\t (#x7932 . #x4F39)\n\t (#x7933 . #x4F56)\n\t (#x7934 . #x4F92)\n\t (#x7935 . #x4F8A)\n\t (#x7936 . #x4F9A)\n\t (#x7937 . #x4F94)\n\t (#x7938 . #x4FCD)\n\t (#x7939 . #x5040)\n\t (#x793A . #x5022)\n\t (#x793B . #x4FFF)\n\t (#x793C . #x501E)\n\t (#x793D . #x5046)\n\t (#x793E . #x5070)\n\t (#x793F . #x5042)\n\t (#x7940 . #x5094)\n\t (#x7941 . #x50F4)\n\t (#x7942 . #x50D8)\n\t (#x7943 . #x514A)\n\t (#x7944 . #x5164)\n\t (#x7945 . #x519D)\n\t (#x7946 . #x51BE)\n\t (#x7947 . #x51EC)\n\t (#x7948 . #x5215)\n\t (#x7949 . #x529C)\n\t (#x794A . #x52A6)\n\t (#x794B . #x52C0)\n\t (#x794C . #x52DB)\n\t (#x794D . #x5300)\n\t (#x794E . #x5307)\n\t (#x794F . #x5324)\n\t (#x7950 . #x5372)\n\t (#x7951 . #x5393)\n\t (#x7952 . #x53B2)\n\t (#x7953 . #x53DD)\n\t (#x7954 . #xFA0E)\n\t (#x7955 . #x549C)\n\t (#x7956 . #x548A)\n\t (#x7957 . #x54A9)\n\t (#x7958 . #x54FF)\n\t (#x7959 . #x5586)\n\t (#x795A . #x5759)\n\t (#x795B . #x5765)\n\t (#x795C . #x57AC)\n\t (#x795D . #x57C8)\n\t (#x795E . #x57C7)\n\t (#x795F . #xFA0F)\n\t (#x7960 . #xFA10)\n\t (#x7961 . #x589E)\n\t (#x7962 . #x58B2)\n\t (#x7963 . #x590B)\n\t (#x7964 . #x5953)\n\t (#x7965 . #x595B)\n\t (#x7966 . #x595D)\n\t (#x7967 . #x5963)\n\t (#x7968 . #x59A4)\n\t (#x7969 . #x59BA)\n\t (#x796A . #x5B56)\n\t (#x796B . #x5BC0)\n\t (#x796C . #x752F)\n\t (#x796D . #x5BD8)\n\t (#x796E . #x5BEC)\n\t (#x796F . #x5C1E)\n\t (#x7970 . #x5CA6)\n\t (#x7971 . #x5CBA)\n\t (#x7972 . #x5CF5)\n\t (#x7973 . #x5D27)\n\t (#x7974 . #x5D53)\n\t (#x7975 . #xFA11)\n\t (#x7976 . #x5D42)\n\t (#x7977 . #x5D6D)\n\t (#x7978 . #x5DB8)\n\t (#x7979 . #x5DB9)\n\t (#x797A . #x5DD0)\n\t (#x797B . #x5F21)\n\t (#x797C . #x5F34)\n\t (#x797D . #x5F67)\n\t (#x797E . #x5FB7)\n\t (#x7A21 . #x5FDE)\n\t (#x7A22 . #x605D)\n\t (#x7A23 . #x6085)\n\t (#x7A24 . #x608A)\n\t (#x7A25 . #x60DE)\n\t (#x7A26 . #x60D5)\n\t (#x7A27 . #x6120)\n\t (#x7A28 . #x60F2)\n\t (#x7A29 . #x6111)\n\t (#x7A2A . #x6137)\n\t (#x7A2B . #x6130)\n\t (#x7A2C . #x6198)\n\t (#x7A2D . #x6213)\n\t (#x7A2E . #x62A6)\n\t (#x7A2F . #x63F5)\n\t (#x7A30 . #x6460)\n\t (#x7A31 . #x649D)\n\t (#x7A32 . #x64CE)\n\t (#x7A33 . #x654E)\n\t (#x7A34 . #x6600)\n\t (#x7A35 . #x6615)\n\t (#x7A36 . #x663B)\n\t (#x7A37 . #x6609)\n\t (#x7A38 . #x662E)\n\t (#x7A39 . #x661E)\n\t (#x7A3A . #x6624)\n\t (#x7A3B . #x6665)\n\t (#x7A3C . #x6657)\n\t (#x7A3D . #x6659)\n\t (#x7A3E . #xFA12)\n\t (#x7A3F . #x6673)\n\t (#x7A40 . #x6699)\n\t (#x7A41 . #x66A0)\n\t (#x7A42 . #x66B2)\n\t (#x7A43 . #x66BF)\n\t (#x7A44 . #x66FA)\n\t (#x7A45 . #x670E)\n\t (#x7A46 . #xF929)\n\t (#x7A47 . #x6766)\n\t (#x7A48 . #x67BB)\n\t (#x7A49 . #x6852)\n\t (#x7A4A . #x67C0)\n\t (#x7A4B . #x6801)\n\t (#x7A4C . #x6844)\n\t (#x7A4D . #x68CF)\n\t (#x7A4E . #xFA13)\n\t (#x7A4F . #x6968)\n\t (#x7A50 . #xFA14)\n\t (#x7A51 . #x6998)\n\t (#x7A52 . #x69E2)\n\t (#x7A53 . #x6A30)\n\t (#x7A54 . #x6A6B)\n\t (#x7A55 . #x6A46)\n\t (#x7A56 . #x6A73)\n\t (#x7A57 . #x6A7E)\n\t (#x7A58 . #x6AE2)\n\t (#x7A59 . #x6AE4)\n\t (#x7A5A . #x6BD6)\n\t (#x7A5B . #x6C3F)\n\t (#x7A5C . #x6C5C)\n\t (#x7A5D . #x6C86)\n\t (#x7A5E . #x6C6F)\n\t (#x7A5F . #x6CDA)\n\t (#x7A60 . #x6D04)\n\t (#x7A61 . #x6D87)\n\t (#x7A62 . #x6D6F)\n\t (#x7A63 . #x6D96)\n\t (#x7A64 . #x6DAC)\n\t (#x7A65 . #x6DCF)\n\t (#x7A66 . #x6DF8)\n\t (#x7A67 . #x6DF2)\n\t (#x7A68 . #x6DFC)\n\t (#x7A69 . #x6E39)\n\t (#x7A6A . #x6E5C)\n\t (#x7A6B . #x6E27)\n\t (#x7A6C . #x6E3C)\n\t (#x7A6D . #x6EBF)\n\t (#x7A6E . #x6F88)\n\t (#x7A6F . #x6FB5)\n\t (#x7A70 . #x6FF5)\n\t (#x7A71 . #x7005)\n\t (#x7A72 . #x7007)\n\t (#x7A73 . #x7028)\n\t (#x7A74 . #x7085)\n\t (#x7A75 . #x70AB)\n\t (#x7A76 . #x710F)\n\t (#x7A77 . #x7104)\n\t (#x7A78 . #x715C)\n\t (#x7A79 . #x7146)\n\t (#x7A7A . #x7147)\n\t (#x7A7B . #xFA15)\n\t (#x7A7C . #x71C1)\n\t (#x7A7D . #x71FE)\n\t (#x7A7E . #x72B1)\n\t (#x7B21 . #x72BE)\n\t (#x7B22 . #x7324)\n\t (#x7B23 . #xFA16)\n\t (#x7B24 . #x7377)\n\t (#x7B25 . #x73BD)\n\t (#x7B26 . #x73C9)\n\t (#x7B27 . #x73D6)\n\t (#x7B28 . #x73E3)\n\t (#x7B29 . #x73D2)\n\t (#x7B2A . #x7407)\n\t (#x7B2B . #x73F5)\n\t (#x7B2C . #x7426)\n\t (#x7B2D . #x742A)\n\t (#x7B2E . #x7429)\n\t (#x7B2F . #x742E)\n\t (#x7B30 . #x7462)\n\t (#x7B31 . #x7489)\n\t (#x7B32 . #x749F)\n\t (#x7B33 . #x7501)\n\t (#x7B34 . #x756F)\n\t (#x7B35 . #x7682)\n\t (#x7B36 . #x769C)\n\t (#x7B37 . #x769E)\n\t (#x7B38 . #x769B)\n\t (#x7B39 . #x76A6)\n\t (#x7B3A . #xFA17)\n\t (#x7B3B . #x7746)\n\t (#x7B3C . #x52AF)\n\t (#x7B3D . #x7821)\n\t (#x7B3E . #x784E)\n\t (#x7B3F . #x7864)\n\t (#x7B40 . #x787A)\n\t (#x7B41 . #x7930)\n\t (#x7B42 . #xFA18)\n\t (#x7B43 . #xFA19)\n\t (#x7B44 . #xFA1A)\n\t (#x7B45 . #x7994)\n\t (#x7B46 . #xFA1B)\n\t (#x7B47 . #x799B)\n\t (#x7B48 . #x7AD1)\n\t (#x7B49 . #x7AE7)\n\t (#x7B4A . #xFA1C)\n\t (#x7B4B . #x7AEB)\n\t (#x7B4C . #x7B9E)\n\t (#x7B4D . #xFA1D)\n\t (#x7B4E . #x7D48)\n\t (#x7B4F . #x7D5C)\n\t (#x7B50 . #x7DB7)\n\t (#x7B51 . #x7DA0)\n\t (#x7B52 . #x7DD6)\n\t (#x7B53 . #x7E52)\n\t (#x7B54 . #x7F47)\n\t (#x7B55 . #x7FA1)\n\t (#x7B56 . #xFA1E)\n\t (#x7B57 . #x8301)\n\t (#x7B58 . #x8362)\n\t (#x7B59 . #x837F)\n\t (#x7B5A . #x83C7)\n\t (#x7B5B . #x83F6)\n\t (#x7B5C . #x8448)\n\t (#x7B5D . #x84B4)\n\t (#x7B5E . #x8553)\n\t (#x7B5F . #x8559)\n\t (#x7B60 . #x856B)\n\t (#x7B61 . #xFA1F)\n\t (#x7B62 . #x85B0)\n\t (#x7B63 . #xFA20)\n\t (#x7B64 . #xFA21)\n\t (#x7B65 . #x8807)\n\t (#x7B66 . #x88F5)\n\t (#x7B67 . #x8A12)\n\t (#x7B68 . #x8A37)\n\t (#x7B69 . #x8A79)\n\t (#x7B6A . #x8AA7)\n\t (#x7B6B . #x8ABE)\n\t (#x7B6C . #x8ADF)\n\t (#x7B6D . #xFA22)\n\t (#x7B6E . #x8AF6)\n\t (#x7B6F . #x8B53)\n\t (#x7B70 . #x8B7F)\n\t (#x7B71 . #x8CF0)\n\t (#x7B72 . #x8CF4)\n\t (#x7B73 . #x8D12)\n\t (#x7B74 . #x8D76)\n\t (#x7B75 . #xFA23)\n\t (#x7B76 . #x8ECF)\n\t (#x7B77 . #xFA24)\n\t (#x7B78 . #xFA25)\n\t (#x7B79 . #x9067)\n\t (#x7B7A . #x90DE)\n\t (#x7B7B . #xFA26)\n\t (#x7B7C . #x9115)\n\t (#x7B7D . #x9127)\n\t (#x7B7E . #x91DA)\n\t (#x7C21 . #x91D7)\n\t (#x7C22 . #x91DE)\n\t (#x7C23 . #x91ED)\n\t (#x7C24 . #x91EE)\n\t (#x7C25 . #x91E4)\n\t (#x7C26 . #x91E5)\n\t (#x7C27 . #x9206)\n\t (#x7C28 . #x9210)\n\t (#x7C29 . #x920A)\n\t (#x7C2A . #x923A)\n\t (#x7C2B . #x9240)\n\t (#x7C2C . #x923C)\n\t (#x7C2D . #x924E)\n\t (#x7C2E . #x9259)\n\t (#x7C2F . #x9251)\n\t (#x7C30 . #x9239)\n\t (#x7C31 . #x9267)\n\t (#x7C32 . #x92A7)\n\t (#x7C33 . #x9277)\n\t (#x7C34 . #x9278)\n\t (#x7C35 . #x92E7)\n\t (#x7C36 . #x92D7)\n\t (#x7C37 . #x92D9)\n\t (#x7C38 . #x92D0)\n\t (#x7C39 . #xFA27)\n\t (#x7C3A . #x92D5)\n\t (#x7C3B . #x92E0)\n\t (#x7C3C . #x92D3)\n\t (#x7C3D . #x9325)\n\t (#x7C3E . #x9321)\n\t (#x7C3F . #x92FB)\n\t (#x7C40 . #xFA28)\n\t (#x7C41 . #x931E)\n\t (#x7C42 . #x92FF)\n\t (#x7C43 . #x931D)\n\t (#x7C44 . #x9302)\n\t (#x7C45 . #x9370)\n\t (#x7C46 . #x9357)\n\t (#x7C47 . #x93A4)\n\t (#x7C48 . #x93C6)\n\t (#x7C49 . #x93DE)\n\t (#x7C4A . #x93F8)\n\t (#x7C4B . #x9431)\n\t (#x7C4C . #x9445)\n\t (#x7C4D . #x9448)\n\t (#x7C4E . #x9592)\n\t (#x7C4F . #xF9DC)\n\t (#x7C50 . #xFA29)\n\t (#x7C51 . #x969D)\n\t (#x7C52 . #x96AF)\n\t (#x7C53 . #x9733)\n\t (#x7C54 . #x973B)\n\t (#x7C55 . #x9743)\n\t (#x7C56 . #x974D)\n\t (#x7C57 . #x974F)\n\t (#x7C58 . #x9751)\n\t (#x7C59 . #x9755)\n\t (#x7C5A . #x9857)\n\t (#x7C5B . #x9865)\n\t (#x7C5C . #xFA2A)\n\t (#x7C5D . #xFA2B)\n\t (#x7C5E . #x9927)\n\t (#x7C5F . #xFA2C)\n\t (#x7C60 . #x999E)\n\t (#x7C61 . #x9A4E)\n\t (#x7C62 . #x9AD9)\n\t (#x7C63 . #x9ADC)\n\t (#x7C64 . #x9B75)\n\t (#x7C65 . #x9B72)\n\t (#x7C66 . #x9B8F)\n\t (#x7C67 . #x9BB1)\n\t (#x7C68 . #x9BBB)\n\t (#x7C69 . #x9C00)\n\t (#x7C6A . #x9D70)\n\t (#x7C6B . #x9D6B)\n\t (#x7C6C . #xFA2D)\n\t (#x7C6D . #x9E19)\n\t (#x7C6E . #x9ED1)\n\t (#x7C71 . #x2170)\n\t (#x7C72 . #x2171)\n\t (#x7C73 . #x2172)\n\t (#x7C74 . #x2173)\n\t (#x7C75 . #x2174)\n\t (#x7C76 . #x2175)\n\t (#x7C77 . #x2176)\n\t (#x7C78 . #x2177)\n\t (#x7C79 . #x2178)\n\t (#x7C7A . #x2179)\n\t (#x7C7B . #xFFE2)\n\t (#x7C7C . #xFFE4)\n\t (#x7C7D . #xFF07)\n\t (#x7C7E . #xFF02))")
close
close
(trivia "\n  ")
(form "setq")
(trivia " ")
(atom "map")
(trivia " ")
(form "mapcar")
(trivia " ")
(form "lambda")
(trivia " ")
(form "x")
close
(trivia "\n\t\t      ")
(form "cons")
(trivia " ")
(form "decode-char")
(trivia " ")
(atom "'japanese-jisx0208")
(trivia " ")
(form "car")
(trivia " ")
(atom "x")
close
close
(trivia "\n\t\t\t    ")
(form "cdr")
(trivia " ")
(atom "x")
close
close
close
(trivia "\n\t\t    ")
(atom "map")
close
close
(trivia "\n  ")
(form "define-translation-table")
(trivia " ")
(atom "'cp51932-decode")
(trivia " ")
(atom "map")
close
(trivia "\n  ")
(form "mapc")
(trivia " ")
(form "lambda")
(trivia " ")
(form "x")
close
(trivia "\n\t  ")
(form "let")
(trivia " ")
open
(form "tmp")
(trivia " ")
(form "car")
(trivia " ")
(atom "x")
close
close
close
(trivia "\n\t    ")
(form "setcar")
(trivia " ")
(atom "x")
(trivia " ")
(form "cdr")
(trivia " ")
(atom "x")
close
close
(trivia " ")
(form "setcdr")
(trivia " ")
(atom "x")
(trivia " ")
(atom "tmp")
close
close
close
(trivia "\n\t")
(atom "map")
close
(trivia "\n  ")
(form "define-translation-table")
(trivia " ")
(atom "'cp51932-encode")
(trivia " ")
(atom "map")
close
close
(trivia "\n\n")
(form "provide")
(trivia " ")
(atom "'cp51932")
close
(trivia "\n")