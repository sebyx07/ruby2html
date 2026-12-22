# frozen_string_literal: true

module Ruby2html
  class Converter
    # Decodes character references as an HTML parser does.
    module Entities
      # Every named reference of the HTML standard, each followed by its code points in hex.
      # https://html.spec.whatwg.org/entities.json
      NAMED = <<~DATA.split.each_slice(2).to_h.transform_values { |code| code.split('+').map(&:hex).pack('U*') }.freeze
        Aacute C1 aacute E1 Abreve 102 abreve 103 ac 223E acd 223F acE 223E+333 Acirc C2 acirc E2 acute B4 Acy 410 acy
        430 AElig C6 aelig E6 af 2061 Afr 1D504 afr 1D51E Agrave C0 agrave E0 alefsym 2135 aleph 2135 Alpha 391 alpha
        3B1 Amacr 100 amacr 101 amalg 2A3F AMP 26 amp 26 And 2A53 and 2227 andand 2A55 andd 2A5C andslope 2A58 andv
        2A5A ang 2220 ange 29A4 angle 2220 angmsd 2221 angmsdaa 29A8 angmsdab 29A9 angmsdac 29AA angmsdad 29AB
        angmsdae 29AC angmsdaf 29AD angmsdag 29AE angmsdah 29AF angrt 221F angrtvb 22BE angrtvbd 299D angsph 2222
        angst C5 angzarr 237C Aogon 104 aogon 105 Aopf 1D538 aopf 1D552 ap 2248 apacir 2A6F apE 2A70 ape 224A apid
        224B apos 27 ApplyFunction 2061 approx 2248 approxeq 224A Aring C5 aring E5 Ascr 1D49C ascr 1D4B6 Assign 2254
        ast 2A asymp 2248 asympeq 224D Atilde C3 atilde E3 Auml C4 auml E4 awconint 2233 awint 2A11 backcong 224C
        backepsilon 3F6 backprime 2035 backsim 223D backsimeq 22CD Backslash 2216 Barv 2AE7 barvee 22BD Barwed 2306
        barwed 2305 barwedge 2305 bbrk 23B5 bbrktbrk 23B6 bcong 224C Bcy 411 bcy 431 bdquo 201E becaus 2235 Because
        2235 because 2235 bemptyv 29B0 bepsi 3F6 bernou 212C Bernoullis 212C Beta 392 beta 3B2 beth 2136 between 226C
        Bfr 1D505 bfr 1D51F bigcap 22C2 bigcirc 25EF bigcup 22C3 bigodot 2A00 bigoplus 2A01 bigotimes 2A02 bigsqcup
        2A06 bigstar 2605 bigtriangledown 25BD bigtriangleup 25B3 biguplus 2A04 bigvee 22C1 bigwedge 22C0 bkarow 290D
        blacklozenge 29EB blacksquare 25AA blacktriangle 25B4 blacktriangledown 25BE blacktriangleleft 25C2
        blacktriangleright 25B8 blank 2423 blk12 2592 blk14 2591 blk34 2593 block 2588 bne 3D+20E5 bnequiv 2261+20E5
        bNot 2AED bnot 2310 Bopf 1D539 bopf 1D553 bot 22A5 bottom 22A5 bowtie 22C8 boxbox 29C9 boxDL 2557 boxDl 2556
        boxdL 2555 boxdl 2510 boxDR 2554 boxDr 2553 boxdR 2552 boxdr 250C boxH 2550 boxh 2500 boxHD 2566 boxHd 2564
        boxhD 2565 boxhd 252C boxHU 2569 boxHu 2567 boxhU 2568 boxhu 2534 boxminus 229F boxplus 229E boxtimes 22A0
        boxUL 255D boxUl 255C boxuL 255B boxul 2518 boxUR 255A boxUr 2559 boxuR 2558 boxur 2514 boxV 2551 boxv 2502
        boxVH 256C boxVh 256B boxvH 256A boxvh 253C boxVL 2563 boxVl 2562 boxvL 2561 boxvl 2524 boxVR 2560 boxVr 255F
        boxvR 255E boxvr 251C bprime 2035 Breve 2D8 breve 2D8 brvbar A6 Bscr 212C bscr 1D4B7 bsemi 204F bsim 223D
        bsime 22CD bsol 5C bsolb 29C5 bsolhsub 27C8 bull 2022 bullet 2022 bump 224E bumpE 2AAE bumpe 224F Bumpeq 224E
        bumpeq 224F Cacute 106 cacute 107 Cap 22D2 cap 2229 capand 2A44 capbrcup 2A49 capcap 2A4B capcup 2A47 capdot
        2A40 CapitalDifferentialD 2145 caps 2229+FE00 caret 2041 caron 2C7 Cayleys 212D ccaps 2A4D Ccaron 10C ccaron
        10D Ccedil C7 ccedil E7 Ccirc 108 ccirc 109 Cconint 2230 ccups 2A4C ccupssm 2A50 Cdot 10A cdot 10B cedil B8
        Cedilla B8 cemptyv 29B2 cent A2 CenterDot B7 centerdot B7 Cfr 212D cfr 1D520 CHcy 427 chcy 447 check 2713
        checkmark 2713 Chi 3A7 chi 3C7 cir 25CB circ 2C6 circeq 2257 circlearrowleft 21BA circlearrowright 21BB
        circledast 229B circledcirc 229A circleddash 229D CircleDot 2299 circledR AE circledS 24C8 CircleMinus 2296
        CirclePlus 2295 CircleTimes 2297 cirE 29C3 cire 2257 cirfnint 2A10 cirmid 2AEF cirscir 29C2
        ClockwiseContourIntegral 2232 CloseCurlyDoubleQuote 201D CloseCurlyQuote 2019 clubs 2663 clubsuit 2663 Colon
        2237 colon 3A Colone 2A74 colone 2254 coloneq 2254 comma 2C commat 40 comp 2201 compfn 2218 complement 2201
        complexes 2102 cong 2245 congdot 2A6D Congruent 2261 Conint 222F conint 222E ContourIntegral 222E Copf 2102
        copf 1D554 coprod 2210 Coproduct 2210 COPY A9 copy A9 copysr 2117 CounterClockwiseContourIntegral 2233 crarr
        21B5 Cross 2A2F cross 2717 Cscr 1D49E cscr 1D4B8 csub 2ACF csube 2AD1 csup 2AD0 csupe 2AD2 ctdot 22EF cudarrl
        2938 cudarrr 2935 cuepr 22DE cuesc 22DF cularr 21B6 cularrp 293D Cup 22D3 cup 222A cupbrcap 2A48 CupCap 224D
        cupcap 2A46 cupcup 2A4A cupdot 228D cupor 2A45 cups 222A+FE00 curarr 21B7 curarrm 293C curlyeqprec 22DE
        curlyeqsucc 22DF curlyvee 22CE curlywedge 22CF curren A4 curvearrowleft 21B6 curvearrowright 21B7 cuvee 22CE
        cuwed 22CF cwconint 2232 cwint 2231 cylcty 232D Dagger 2021 dagger 2020 daleth 2138 Darr 21A1 dArr 21D3 darr
        2193 dash 2010 Dashv 2AE4 dashv 22A3 dbkarow 290F dblac 2DD Dcaron 10E dcaron 10F Dcy 414 dcy 434 DD 2145 dd
        2146 ddagger 2021 ddarr 21CA DDotrahd 2911 ddotseq 2A77 deg B0 Del 2207 Delta 394 delta 3B4 demptyv 29B1
        dfisht 297F Dfr 1D507 dfr 1D521 dHar 2965 dharl 21C3 dharr 21C2 DiacriticalAcute B4 DiacriticalDot 2D9
        DiacriticalDoubleAcute 2DD DiacriticalGrave 60 DiacriticalTilde 2DC diam 22C4 Diamond 22C4 diamond 22C4
        diamondsuit 2666 diams 2666 die A8 DifferentialD 2146 digamma 3DD disin 22F2 div F7 divide F7 divideontimes
        22C7 divonx 22C7 DJcy 402 djcy 452 dlcorn 231E dlcrop 230D dollar 24 Dopf 1D53B dopf 1D555 Dot A8 dot 2D9
        DotDot 20DC doteq 2250 doteqdot 2251 DotEqual 2250 dotminus 2238 dotplus 2214 dotsquare 22A1 doublebarwedge
        2306 DoubleContourIntegral 222F DoubleDot A8 DoubleDownArrow 21D3 DoubleLeftArrow 21D0 DoubleLeftRightArrow
        21D4 DoubleLeftTee 2AE4 DoubleLongLeftArrow 27F8 DoubleLongLeftRightArrow 27FA DoubleLongRightArrow 27F9
        DoubleRightArrow 21D2 DoubleRightTee 22A8 DoubleUpArrow 21D1 DoubleUpDownArrow 21D5 DoubleVerticalBar 2225
        DownArrow 2193 Downarrow 21D3 downarrow 2193 DownArrowBar 2913 DownArrowUpArrow 21F5 DownBreve 311
        downdownarrows 21CA downharpoonleft 21C3 downharpoonright 21C2 DownLeftRightVector 2950 DownLeftTeeVector 295E
        DownLeftVector 21BD DownLeftVectorBar 2956 DownRightTeeVector 295F DownRightVector 21C1 DownRightVectorBar
        2957 DownTee 22A4 DownTeeArrow 21A7 drbkarow 2910 drcorn 231F drcrop 230C Dscr 1D49F dscr 1D4B9 DScy 405 dscy
        455 dsol 29F6 Dstrok 110 dstrok 111 dtdot 22F1 dtri 25BF dtrif 25BE duarr 21F5 duhar 296F dwangle 29A6 DZcy
        40F dzcy 45F dzigrarr 27FF Eacute C9 eacute E9 easter 2A6E Ecaron 11A ecaron 11B ecir 2256 Ecirc CA ecirc EA
        ecolon 2255 Ecy 42D ecy 44D eDDot 2A77 Edot 116 eDot 2251 edot 117 ee 2147 efDot 2252 Efr 1D508 efr 1D522 eg
        2A9A Egrave C8 egrave E8 egs 2A96 egsdot 2A98 el 2A99 Element 2208 elinters 23E7 ell 2113 els 2A95 elsdot 2A97
        Emacr 112 emacr 113 empty 2205 emptyset 2205 EmptySmallSquare 25FB emptyv 2205 EmptyVerySmallSquare 25AB emsp
        2003 emsp13 2004 emsp14 2005 ENG 14A eng 14B ensp 2002 Eogon 118 eogon 119 Eopf 1D53C eopf 1D556 epar 22D5
        eparsl 29E3 eplus 2A71 epsi 3B5 Epsilon 395 epsilon 3B5 epsiv 3F5 eqcirc 2256 eqcolon 2255 eqsim 2242
        eqslantgtr 2A96 eqslantless 2A95 Equal 2A75 equals 3D EqualTilde 2242 equest 225F Equilibrium 21CC equiv 2261
        equivDD 2A78 eqvparsl 29E5 erarr 2971 erDot 2253 Escr 2130 escr 212F esdot 2250 Esim 2A73 esim 2242 Eta 397
        eta 3B7 ETH D0 eth F0 Euml CB euml EB euro 20AC excl 21 exist 2203 Exists 2203 expectation 2130 ExponentialE
        2147 exponentiale 2147 fallingdotseq 2252 Fcy 424 fcy 444 female 2640 ffilig FB03 fflig FB00 ffllig FB04 Ffr
        1D509 ffr 1D523 filig FB01 FilledSmallSquare 25FC FilledVerySmallSquare 25AA fjlig 66+6A flat 266D fllig FB02
        fltns 25B1 fnof 192 Fopf 1D53D fopf 1D557 ForAll 2200 forall 2200 fork 22D4 forkv 2AD9 Fouriertrf 2131
        fpartint 2A0D frac12 BD frac13 2153 frac14 BC frac15 2155 frac16 2159 frac18 215B frac23 2154 frac25 2156
        frac34 BE frac35 2157 frac38 215C frac45 2158 frac56 215A frac58 215D frac78 215E frasl 2044 frown 2322 Fscr
        2131 fscr 1D4BB gacute 1F5 Gamma 393 gamma 3B3 Gammad 3DC gammad 3DD gap 2A86 Gbreve 11E gbreve 11F Gcedil 122
        Gcirc 11C gcirc 11D Gcy 413 gcy 433 Gdot 120 gdot 121 gE 2267 ge 2265 gEl 2A8C gel 22DB geq 2265 geqq 2267
        geqslant 2A7E ges 2A7E gescc 2AA9 gesdot 2A80 gesdoto 2A82 gesdotol 2A84 gesl 22DB+FE00 gesles 2A94 Gfr 1D50A
        gfr 1D524 Gg 22D9 gg 226B ggg 22D9 gimel 2137 GJcy 403 gjcy 453 gl 2277 gla 2AA5 glE 2A92 glj 2AA4 gnap 2A8A
        gnapprox 2A8A gnE 2269 gne 2A88 gneq 2A88 gneqq 2269 gnsim 22E7 Gopf 1D53E gopf 1D558 grave 60 GreaterEqual
        2265 GreaterEqualLess 22DB GreaterFullEqual 2267 GreaterGreater 2AA2 GreaterLess 2277 GreaterSlantEqual 2A7E
        GreaterTilde 2273 Gscr 1D4A2 gscr 210A gsim 2273 gsime 2A8E gsiml 2A90 GT 3E Gt 226B gt 3E gtcc 2AA7 gtcir
        2A7A gtdot 22D7 gtlPar 2995 gtquest 2A7C gtrapprox 2A86 gtrarr 2978 gtrdot 22D7 gtreqless 22DB gtreqqless 2A8C
        gtrless 2277 gtrsim 2273 gvertneqq 2269+FE00 gvnE 2269+FE00 Hacek 2C7 hairsp 200A half BD hamilt 210B HARDcy
        42A hardcy 44A hArr 21D4 harr 2194 harrcir 2948 harrw 21AD Hat 5E hbar 210F Hcirc 124 hcirc 125 hearts 2665
        heartsuit 2665 hellip 2026 hercon 22B9 Hfr 210C hfr 1D525 HilbertSpace 210B hksearow 2925 hkswarow 2926 hoarr
        21FF homtht 223B hookleftarrow 21A9 hookrightarrow 21AA Hopf 210D hopf 1D559 horbar 2015 HorizontalLine 2500
        Hscr 210B hscr 1D4BD hslash 210F Hstrok 126 hstrok 127 HumpDownHump 224E HumpEqual 224F hybull 2043 hyphen
        2010 Iacute CD iacute ED ic 2063 Icirc CE icirc EE Icy 418 icy 438 Idot 130 IEcy 415 iecy 435 iexcl A1 iff
        21D4 Ifr 2111 ifr 1D526 Igrave CC igrave EC ii 2148 iiiint 2A0C iiint 222D iinfin 29DC iiota 2129 IJlig 132
        ijlig 133 Im 2111 Imacr 12A imacr 12B image 2111 ImaginaryI 2148 imagline 2110 imagpart 2111 imath 131 imof
        22B7 imped 1B5 Implies 21D2 in 2208 incare 2105 infin 221E infintie 29DD inodot 131 Int 222C int 222B intcal
        22BA integers 2124 Integral 222B intercal 22BA Intersection 22C2 intlarhk 2A17 intprod 2A3C InvisibleComma
        2063 InvisibleTimes 2062 IOcy 401 iocy 451 Iogon 12E iogon 12F Iopf 1D540 iopf 1D55A Iota 399 iota 3B9 iprod
        2A3C iquest BF Iscr 2110 iscr 1D4BE isin 2208 isindot 22F5 isinE 22F9 isins 22F4 isinsv 22F3 isinv 2208 it
        2062 Itilde 128 itilde 129 Iukcy 406 iukcy 456 Iuml CF iuml EF Jcirc 134 jcirc 135 Jcy 419 jcy 439 Jfr 1D50D
        jfr 1D527 jmath 237 Jopf 1D541 jopf 1D55B Jscr 1D4A5 jscr 1D4BF Jsercy 408 jsercy 458 Jukcy 404 jukcy 454
        Kappa 39A kappa 3BA kappav 3F0 Kcedil 136 kcedil 137 Kcy 41A kcy 43A Kfr 1D50E kfr 1D528 kgreen 138 KHcy 425
        khcy 445 KJcy 40C kjcy 45C Kopf 1D542 kopf 1D55C Kscr 1D4A6 kscr 1D4C0 lAarr 21DA Lacute 139 lacute 13A
        laemptyv 29B4 lagran 2112 Lambda 39B lambda 3BB Lang 27EA lang 27E8 langd 2991 langle 27E8 lap 2A85 Laplacetrf
        2112 laquo AB Larr 219E lArr 21D0 larr 2190 larrb 21E4 larrbfs 291F larrfs 291D larrhk 21A9 larrlp 21AB larrpl
        2939 larrsim 2973 larrtl 21A2 lat 2AAB lAtail 291B latail 2919 late 2AAD lates 2AAD+FE00 lBarr 290E lbarr 290C
        lbbrk 2772 lbrace 7B lbrack 5B lbrke 298B lbrksld 298F lbrkslu 298D Lcaron 13D lcaron 13E Lcedil 13B lcedil
        13C lceil 2308 lcub 7B Lcy 41B lcy 43B ldca 2936 ldquo 201C ldquor 201E ldrdhar 2967 ldrushar 294B ldsh 21B2
        lE 2266 le 2264 LeftAngleBracket 27E8 LeftArrow 2190 Leftarrow 21D0 leftarrow 2190 LeftArrowBar 21E4
        LeftArrowRightArrow 21C6 leftarrowtail 21A2 LeftCeiling 2308 LeftDoubleBracket 27E6 LeftDownTeeVector 2961
        LeftDownVector 21C3 LeftDownVectorBar 2959 LeftFloor 230A leftharpoondown 21BD leftharpoonup 21BC
        leftleftarrows 21C7 LeftRightArrow 2194 Leftrightarrow 21D4 leftrightarrow 2194 leftrightarrows 21C6
        leftrightharpoons 21CB leftrightsquigarrow 21AD LeftRightVector 294E LeftTee 22A3 LeftTeeArrow 21A4
        LeftTeeVector 295A leftthreetimes 22CB LeftTriangle 22B2 LeftTriangleBar 29CF LeftTriangleEqual 22B4
        LeftUpDownVector 2951 LeftUpTeeVector 2960 LeftUpVector 21BF LeftUpVectorBar 2958 LeftVector 21BC
        LeftVectorBar 2952 lEg 2A8B leg 22DA leq 2264 leqq 2266 leqslant 2A7D les 2A7D lescc 2AA8 lesdot 2A7F lesdoto
        2A81 lesdotor 2A83 lesg 22DA+FE00 lesges 2A93 lessapprox 2A85 lessdot 22D6 lesseqgtr 22DA lesseqqgtr 2A8B
        LessEqualGreater 22DA LessFullEqual 2266 LessGreater 2276 lessgtr 2276 LessLess 2AA1 lesssim 2272
        LessSlantEqual 2A7D LessTilde 2272 lfisht 297C lfloor 230A Lfr 1D50F lfr 1D529 lg 2276 lgE 2A91 lHar 2962
        lhard 21BD lharu 21BC lharul 296A lhblk 2584 LJcy 409 ljcy 459 Ll 22D8 ll 226A llarr 21C7 llcorner 231E
        Lleftarrow 21DA llhard 296B lltri 25FA Lmidot 13F lmidot 140 lmoust 23B0 lmoustache 23B0 lnap 2A89 lnapprox
        2A89 lnE 2268 lne 2A87 lneq 2A87 lneqq 2268 lnsim 22E6 loang 27EC loarr 21FD lobrk 27E6 LongLeftArrow 27F5
        Longleftarrow 27F8 longleftarrow 27F5 LongLeftRightArrow 27F7 Longleftrightarrow 27FA longleftrightarrow 27F7
        longmapsto 27FC LongRightArrow 27F6 Longrightarrow 27F9 longrightarrow 27F6 looparrowleft 21AB looparrowright
        21AC lopar 2985 Lopf 1D543 lopf 1D55D loplus 2A2D lotimes 2A34 lowast 2217 lowbar 5F LowerLeftArrow 2199
        LowerRightArrow 2198 loz 25CA lozenge 25CA lozf 29EB lpar 28 lparlt 2993 lrarr 21C6 lrcorner 231F lrhar 21CB
        lrhard 296D lrm 200E lrtri 22BF lsaquo 2039 Lscr 2112 lscr 1D4C1 Lsh 21B0 lsh 21B0 lsim 2272 lsime 2A8D lsimg
        2A8F lsqb 5B lsquo 2018 lsquor 201A Lstrok 141 lstrok 142 LT 3C Lt 226A lt 3C ltcc 2AA6 ltcir 2A79 ltdot 22D6
        lthree 22CB ltimes 22C9 ltlarr 2976 ltquest 2A7B ltri 25C3 ltrie 22B4 ltrif 25C2 ltrPar 2996 lurdshar 294A
        luruhar 2966 lvertneqq 2268+FE00 lvnE 2268+FE00 macr AF male 2642 malt 2720 maltese 2720 Map 2905 map 21A6
        mapsto 21A6 mapstodown 21A7 mapstoleft 21A4 mapstoup 21A5 marker 25AE mcomma 2A29 Mcy 41C mcy 43C mdash 2014
        mDDot 223A measuredangle 2221 MediumSpace 205F Mellintrf 2133 Mfr 1D510 mfr 1D52A mho 2127 micro B5 mid 2223
        midast 2A midcir 2AF0 middot B7 minus 2212 minusb 229F minusd 2238 minusdu 2A2A MinusPlus 2213 mlcp 2ADB mldr
        2026 mnplus 2213 models 22A7 Mopf 1D544 mopf 1D55E mp 2213 Mscr 2133 mscr 1D4C2 mstpos 223E Mu 39C mu 3BC
        multimap 22B8 mumap 22B8 nabla 2207 Nacute 143 nacute 144 nang 2220+20D2 nap 2249 napE 2A70+338 napid 224B+338
        napos 149 napprox 2249 natur 266E natural 266E naturals 2115 nbsp A0 nbump 224E+338 nbumpe 224F+338 ncap 2A43
        Ncaron 147 ncaron 148 Ncedil 145 ncedil 146 ncong 2247 ncongdot 2A6D+338 ncup 2A42 Ncy 41D ncy 43D ndash 2013
        ne 2260 nearhk 2924 neArr 21D7 nearr 2197 nearrow 2197 nedot 2250+338 NegativeMediumSpace 200B
        NegativeThickSpace 200B NegativeThinSpace 200B NegativeVeryThinSpace 200B nequiv 2262 nesear 2928 nesim
        2242+338 NestedGreaterGreater 226B NestedLessLess 226A NewLine A nexist 2204 nexists 2204 Nfr 1D511 nfr 1D52B
        ngE 2267+338 nge 2271 ngeq 2271 ngeqq 2267+338 ngeqslant 2A7E+338 nges 2A7E+338 nGg 22D9+338 ngsim 2275 nGt
        226B+20D2 ngt 226F ngtr 226F nGtv 226B+338 nhArr 21CE nharr 21AE nhpar 2AF2 ni 220B nis 22FC nisd 22FA niv
        220B NJcy 40A njcy 45A nlArr 21CD nlarr 219A nldr 2025 nlE 2266+338 nle 2270 nLeftarrow 21CD nleftarrow 219A
        nLeftrightarrow 21CE nleftrightarrow 21AE nleq 2270 nleqq 2266+338 nleqslant 2A7D+338 nles 2A7D+338 nless 226E
        nLl 22D8+338 nlsim 2274 nLt 226A+20D2 nlt 226E nltri 22EA nltrie 22EC nLtv 226A+338 nmid 2224 NoBreak 2060
        NonBreakingSpace A0 Nopf 2115 nopf 1D55F Not 2AEC not AC NotCongruent 2262 NotCupCap 226D NotDoubleVerticalBar
        2226 NotElement 2209 NotEqual 2260 NotEqualTilde 2242+338 NotExists 2204 NotGreater 226F NotGreaterEqual 2271
        NotGreaterFullEqual 2267+338 NotGreaterGreater 226B+338 NotGreaterLess 2279 NotGreaterSlantEqual 2A7E+338
        NotGreaterTilde 2275 NotHumpDownHump 224E+338 NotHumpEqual 224F+338 notin 2209 notindot 22F5+338 notinE
        22F9+338 notinva 2209 notinvb 22F7 notinvc 22F6 NotLeftTriangle 22EA NotLeftTriangleBar 29CF+338
        NotLeftTriangleEqual 22EC NotLess 226E NotLessEqual 2270 NotLessGreater 2278 NotLessLess 226A+338
        NotLessSlantEqual 2A7D+338 NotLessTilde 2274 NotNestedGreaterGreater 2AA2+338 NotNestedLessLess 2AA1+338 notni
        220C notniva 220C notnivb 22FE notnivc 22FD NotPrecedes 2280 NotPrecedesEqual 2AAF+338 NotPrecedesSlantEqual
        22E0 NotReverseElement 220C NotRightTriangle 22EB NotRightTriangleBar 29D0+338 NotRightTriangleEqual 22ED
        NotSquareSubset 228F+338 NotSquareSubsetEqual 22E2 NotSquareSuperset 2290+338 NotSquareSupersetEqual 22E3
        NotSubset 2282+20D2 NotSubsetEqual 2288 NotSucceeds 2281 NotSucceedsEqual 2AB0+338 NotSucceedsSlantEqual 22E1
        NotSucceedsTilde 227F+338 NotSuperset 2283+20D2 NotSupersetEqual 2289 NotTilde 2241 NotTildeEqual 2244
        NotTildeFullEqual 2247 NotTildeTilde 2249 NotVerticalBar 2224 npar 2226 nparallel 2226 nparsl 2AFD+20E5 npart
        2202+338 npolint 2A14 npr 2280 nprcue 22E0 npre 2AAF+338 nprec 2280 npreceq 2AAF+338 nrArr 21CF nrarr 219B
        nrarrc 2933+338 nrarrw 219D+338 nRightarrow 21CF nrightarrow 219B nrtri 22EB nrtrie 22ED nsc 2281 nsccue 22E1
        nsce 2AB0+338 Nscr 1D4A9 nscr 1D4C3 nshortmid 2224 nshortparallel 2226 nsim 2241 nsime 2244 nsimeq 2244 nsmid
        2224 nspar 2226 nsqsube 22E2 nsqsupe 22E3 nsub 2284 nsubE 2AC5+338 nsube 2288 nsubset 2282+20D2 nsubseteq 2288
        nsubseteqq 2AC5+338 nsucc 2281 nsucceq 2AB0+338 nsup 2285 nsupE 2AC6+338 nsupe 2289 nsupset 2283+20D2
        nsupseteq 2289 nsupseteqq 2AC6+338 ntgl 2279 Ntilde D1 ntilde F1 ntlg 2278 ntriangleleft 22EA ntrianglelefteq
        22EC ntriangleright 22EB ntrianglerighteq 22ED Nu 39D nu 3BD num 23 numero 2116 numsp 2007 nvap 224D+20D2
        nVDash 22AF nVdash 22AE nvDash 22AD nvdash 22AC nvge 2265+20D2 nvgt 3E+20D2 nvHarr 2904 nvinfin 29DE nvlArr
        2902 nvle 2264+20D2 nvlt 3C+20D2 nvltrie 22B4+20D2 nvrArr 2903 nvrtrie 22B5+20D2 nvsim 223C+20D2 nwarhk 2923
        nwArr 21D6 nwarr 2196 nwarrow 2196 nwnear 2927 Oacute D3 oacute F3 oast 229B ocir 229A Ocirc D4 ocirc F4 Ocy
        41E ocy 43E odash 229D Odblac 150 odblac 151 odiv 2A38 odot 2299 odsold 29BC OElig 152 oelig 153 ofcir 29BF
        Ofr 1D512 ofr 1D52C ogon 2DB Ograve D2 ograve F2 ogt 29C1 ohbar 29B5 ohm 3A9 oint 222E olarr 21BA olcir 29BE
        olcross 29BB oline 203E olt 29C0 Omacr 14C omacr 14D Omega 3A9 omega 3C9 Omicron 39F omicron 3BF omid 29B6
        ominus 2296 Oopf 1D546 oopf 1D560 opar 29B7 OpenCurlyDoubleQuote 201C OpenCurlyQuote 2018 operp 29B9 oplus
        2295 Or 2A54 or 2228 orarr 21BB ord 2A5D order 2134 orderof 2134 ordf AA ordm BA origof 22B6 oror 2A56 orslope
        2A57 orv 2A5B oS 24C8 Oscr 1D4AA oscr 2134 Oslash D8 oslash F8 osol 2298 Otilde D5 otilde F5 Otimes 2A37
        otimes 2297 otimesas 2A36 Ouml D6 ouml F6 ovbar 233D OverBar 203E OverBrace 23DE OverBracket 23B4
        OverParenthesis 23DC par 2225 para B6 parallel 2225 parsim 2AF3 parsl 2AFD part 2202 PartialD 2202 Pcy 41F pcy
        43F percnt 25 period 2E permil 2030 perp 22A5 pertenk 2031 Pfr 1D513 pfr 1D52D Phi 3A6 phi 3C6 phiv 3D5 phmmat
        2133 phone 260E Pi 3A0 pi 3C0 pitchfork 22D4 piv 3D6 planck 210F planckh 210E plankv 210F plus 2B plusacir
        2A23 plusb 229E pluscir 2A22 plusdo 2214 plusdu 2A25 pluse 2A72 PlusMinus B1 plusmn B1 plussim 2A26 plustwo
        2A27 pm B1 Poincareplane 210C pointint 2A15 Popf 2119 popf 1D561 pound A3 Pr 2ABB pr 227A prap 2AB7 prcue 227C
        prE 2AB3 pre 2AAF prec 227A precapprox 2AB7 preccurlyeq 227C Precedes 227A PrecedesEqual 2AAF
        PrecedesSlantEqual 227C PrecedesTilde 227E preceq 2AAF precnapprox 2AB9 precneqq 2AB5 precnsim 22E8 precsim
        227E Prime 2033 prime 2032 primes 2119 prnap 2AB9 prnE 2AB5 prnsim 22E8 prod 220F Product 220F profalar 232E
        profline 2312 profsurf 2313 prop 221D Proportion 2237 Proportional 221D propto 221D prsim 227E prurel 22B0
        Pscr 1D4AB pscr 1D4C5 Psi 3A8 psi 3C8 puncsp 2008 Qfr 1D514 qfr 1D52E qint 2A0C Qopf 211A qopf 1D562 qprime
        2057 Qscr 1D4AC qscr 1D4C6 quaternions 210D quatint 2A16 quest 3F questeq 225F QUOT 22 quot 22 rAarr 21DB race
        223D+331 Racute 154 racute 155 radic 221A raemptyv 29B3 Rang 27EB rang 27E9 rangd 2992 range 29A5 rangle 27E9
        raquo BB Rarr 21A0 rArr 21D2 rarr 2192 rarrap 2975 rarrb 21E5 rarrbfs 2920 rarrc 2933 rarrfs 291E rarrhk 21AA
        rarrlp 21AC rarrpl 2945 rarrsim 2974 Rarrtl 2916 rarrtl 21A3 rarrw 219D rAtail 291C ratail 291A ratio 2236
        rationals 211A RBarr 2910 rBarr 290F rbarr 290D rbbrk 2773 rbrace 7D rbrack 5D rbrke 298C rbrksld 298E rbrkslu
        2990 Rcaron 158 rcaron 159 Rcedil 156 rcedil 157 rceil 2309 rcub 7D Rcy 420 rcy 440 rdca 2937 rdldhar 2969
        rdquo 201D rdquor 201D rdsh 21B3 Re 211C real 211C realine 211B realpart 211C reals 211D rect 25AD REG AE reg
        AE ReverseElement 220B ReverseEquilibrium 21CB ReverseUpEquilibrium 296F rfisht 297D rfloor 230B Rfr 211C rfr
        1D52F rHar 2964 rhard 21C1 rharu 21C0 rharul 296C Rho 3A1 rho 3C1 rhov 3F1 RightAngleBracket 27E9 RightArrow
        2192 Rightarrow 21D2 rightarrow 2192 RightArrowBar 21E5 RightArrowLeftArrow 21C4 rightarrowtail 21A3
        RightCeiling 2309 RightDoubleBracket 27E7 RightDownTeeVector 295D RightDownVector 21C2 RightDownVectorBar 2955
        RightFloor 230B rightharpoondown 21C1 rightharpoonup 21C0 rightleftarrows 21C4 rightleftharpoons 21CC
        rightrightarrows 21C9 rightsquigarrow 219D RightTee 22A2 RightTeeArrow 21A6 RightTeeVector 295B
        rightthreetimes 22CC RightTriangle 22B3 RightTriangleBar 29D0 RightTriangleEqual 22B5 RightUpDownVector 294F
        RightUpTeeVector 295C RightUpVector 21BE RightUpVectorBar 2954 RightVector 21C0 RightVectorBar 2953 ring 2DA
        risingdotseq 2253 rlarr 21C4 rlhar 21CC rlm 200F rmoust 23B1 rmoustache 23B1 rnmid 2AEE roang 27ED roarr 21FE
        robrk 27E7 ropar 2986 Ropf 211D ropf 1D563 roplus 2A2E rotimes 2A35 RoundImplies 2970 rpar 29 rpargt 2994
        rppolint 2A12 rrarr 21C9 Rrightarrow 21DB rsaquo 203A Rscr 211B rscr 1D4C7 Rsh 21B1 rsh 21B1 rsqb 5D rsquo
        2019 rsquor 2019 rthree 22CC rtimes 22CA rtri 25B9 rtrie 22B5 rtrif 25B8 rtriltri 29CE RuleDelayed 29F4
        ruluhar 2968 rx 211E Sacute 15A sacute 15B sbquo 201A Sc 2ABC sc 227B scap 2AB8 Scaron 160 scaron 161 sccue
        227D scE 2AB4 sce 2AB0 Scedil 15E scedil 15F Scirc 15C scirc 15D scnap 2ABA scnE 2AB6 scnsim 22E9 scpolint
        2A13 scsim 227F Scy 421 scy 441 sdot 22C5 sdotb 22A1 sdote 2A66 searhk 2925 seArr 21D8 searr 2198 searrow 2198
        sect A7 semi 3B seswar 2929 setminus 2216 setmn 2216 sext 2736 Sfr 1D516 sfr 1D530 sfrown 2322 sharp 266F
        SHCHcy 429 shchcy 449 SHcy 428 shcy 448 ShortDownArrow 2193 ShortLeftArrow 2190 shortmid 2223 shortparallel
        2225 ShortRightArrow 2192 ShortUpArrow 2191 shy AD Sigma 3A3 sigma 3C3 sigmaf 3C2 sigmav 3C2 sim 223C simdot
        2A6A sime 2243 simeq 2243 simg 2A9E simgE 2AA0 siml 2A9D simlE 2A9F simne 2246 simplus 2A24 simrarr 2972 slarr
        2190 SmallCircle 2218 smallsetminus 2216 smashp 2A33 smeparsl 29E4 smid 2223 smile 2323 smt 2AAA smte 2AAC
        smtes 2AAC+FE00 SOFTcy 42C softcy 44C sol 2F solb 29C4 solbar 233F Sopf 1D54A sopf 1D564 spades 2660 spadesuit
        2660 spar 2225 sqcap 2293 sqcaps 2293+FE00 sqcup 2294 sqcups 2294+FE00 Sqrt 221A sqsub 228F sqsube 2291
        sqsubset 228F sqsubseteq 2291 sqsup 2290 sqsupe 2292 sqsupset 2290 sqsupseteq 2292 squ 25A1 Square 25A1 square
        25A1 SquareIntersection 2293 SquareSubset 228F SquareSubsetEqual 2291 SquareSuperset 2290 SquareSupersetEqual
        2292 SquareUnion 2294 squarf 25AA squf 25AA srarr 2192 Sscr 1D4AE sscr 1D4C8 ssetmn 2216 ssmile 2323 sstarf
        22C6 Star 22C6 star 2606 starf 2605 straightepsilon 3F5 straightphi 3D5 strns AF Sub 22D0 sub 2282 subdot 2ABD
        subE 2AC5 sube 2286 subedot 2AC3 submult 2AC1 subnE 2ACB subne 228A subplus 2ABF subrarr 2979 Subset 22D0
        subset 2282 subseteq 2286 subseteqq 2AC5 SubsetEqual 2286 subsetneq 228A subsetneqq 2ACB subsim 2AC7 subsub
        2AD5 subsup 2AD3 succ 227B succapprox 2AB8 succcurlyeq 227D Succeeds 227B SucceedsEqual 2AB0
        SucceedsSlantEqual 227D SucceedsTilde 227F succeq 2AB0 succnapprox 2ABA succneqq 2AB6 succnsim 22E9 succsim
        227F SuchThat 220B Sum 2211 sum 2211 sung 266A Sup 22D1 sup 2283 sup1 B9 sup2 B2 sup3 B3 supdot 2ABE supdsub
        2AD8 supE 2AC6 supe 2287 supedot 2AC4 Superset 2283 SupersetEqual 2287 suphsol 27C9 suphsub 2AD7 suplarr 297B
        supmult 2AC2 supnE 2ACC supne 228B supplus 2AC0 Supset 22D1 supset 2283 supseteq 2287 supseteqq 2AC6 supsetneq
        228B supsetneqq 2ACC supsim 2AC8 supsub 2AD4 supsup 2AD6 swarhk 2926 swArr 21D9 swarr 2199 swarrow 2199 swnwar
        292A szlig DF Tab 9 target 2316 Tau 3A4 tau 3C4 tbrk 23B4 Tcaron 164 tcaron 165 Tcedil 162 tcedil 163 Tcy 422
        tcy 442 tdot 20DB telrec 2315 Tfr 1D517 tfr 1D531 there4 2234 Therefore 2234 therefore 2234 Theta 398 theta
        3B8 thetasym 3D1 thetav 3D1 thickapprox 2248 thicksim 223C ThickSpace 205F+200A thinsp 2009 ThinSpace 2009
        thkap 2248 thksim 223C THORN DE thorn FE Tilde 223C tilde 2DC TildeEqual 2243 TildeFullEqual 2245 TildeTilde
        2248 times D7 timesb 22A0 timesbar 2A31 timesd 2A30 tint 222D toea 2928 top 22A4 topbot 2336 topcir 2AF1 Topf
        1D54B topf 1D565 topfork 2ADA tosa 2929 tprime 2034 TRADE 2122 trade 2122 triangle 25B5 triangledown 25BF
        triangleleft 25C3 trianglelefteq 22B4 triangleq 225C triangleright 25B9 trianglerighteq 22B5 tridot 25EC trie
        225C triminus 2A3A TripleDot 20DB triplus 2A39 trisb 29CD tritime 2A3B trpezium 23E2 Tscr 1D4AF tscr 1D4C9
        TScy 426 tscy 446 TSHcy 40B tshcy 45B Tstrok 166 tstrok 167 twixt 226C twoheadleftarrow 219E twoheadrightarrow
        21A0 Uacute DA uacute FA Uarr 219F uArr 21D1 uarr 2191 Uarrocir 2949 Ubrcy 40E ubrcy 45E Ubreve 16C ubreve 16D
        Ucirc DB ucirc FB Ucy 423 ucy 443 udarr 21C5 Udblac 170 udblac 171 udhar 296E ufisht 297E Ufr 1D518 ufr 1D532
        Ugrave D9 ugrave F9 uHar 2963 uharl 21BF uharr 21BE uhblk 2580 ulcorn 231C ulcorner 231C ulcrop 230F ultri
        25F8 Umacr 16A umacr 16B uml A8 UnderBar 5F UnderBrace 23DF UnderBracket 23B5 UnderParenthesis 23DD Union 22C3
        UnionPlus 228E Uogon 172 uogon 173 Uopf 1D54C uopf 1D566 UpArrow 2191 Uparrow 21D1 uparrow 2191 UpArrowBar
        2912 UpArrowDownArrow 21C5 UpDownArrow 2195 Updownarrow 21D5 updownarrow 2195 UpEquilibrium 296E upharpoonleft
        21BF upharpoonright 21BE uplus 228E UpperLeftArrow 2196 UpperRightArrow 2197 Upsi 3D2 upsi 3C5 upsih 3D2
        Upsilon 3A5 upsilon 3C5 UpTee 22A5 UpTeeArrow 21A5 upuparrows 21C8 urcorn 231D urcorner 231D urcrop 230E Uring
        16E uring 16F urtri 25F9 Uscr 1D4B0 uscr 1D4CA utdot 22F0 Utilde 168 utilde 169 utri 25B5 utrif 25B4 uuarr
        21C8 Uuml DC uuml FC uwangle 29A7 vangrt 299C varepsilon 3F5 varkappa 3F0 varnothing 2205 varphi 3D5 varpi 3D6
        varpropto 221D vArr 21D5 varr 2195 varrho 3F1 varsigma 3C2 varsubsetneq 228A+FE00 varsubsetneqq 2ACB+FE00
        varsupsetneq 228B+FE00 varsupsetneqq 2ACC+FE00 vartheta 3D1 vartriangleleft 22B2 vartriangleright 22B3 Vbar
        2AEB vBar 2AE8 vBarv 2AE9 Vcy 412 vcy 432 VDash 22AB Vdash 22A9 vDash 22A8 vdash 22A2 Vdashl 2AE6 Vee 22C1 vee
        2228 veebar 22BB veeeq 225A vellip 22EE Verbar 2016 verbar 7C Vert 2016 vert 7C VerticalBar 2223 VerticalLine
        7C VerticalSeparator 2758 VerticalTilde 2240 VeryThinSpace 200A Vfr 1D519 vfr 1D533 vltri 22B2 vnsub 2282+20D2
        vnsup 2283+20D2 Vopf 1D54D vopf 1D567 vprop 221D vrtri 22B3 Vscr 1D4B1 vscr 1D4CB vsubnE 2ACB+FE00 vsubne
        228A+FE00 vsupnE 2ACC+FE00 vsupne 228B+FE00 Vvdash 22AA vzigzag 299A Wcirc 174 wcirc 175 wedbar 2A5F Wedge
        22C0 wedge 2227 wedgeq 2259 weierp 2118 Wfr 1D51A wfr 1D534 Wopf 1D54E wopf 1D568 wp 2118 wr 2240 wreath 2240
        Wscr 1D4B2 wscr 1D4CC xcap 22C2 xcirc 25EF xcup 22C3 xdtri 25BD Xfr 1D51B xfr 1D535 xhArr 27FA xharr 27F7 Xi
        39E xi 3BE xlArr 27F8 xlarr 27F5 xmap 27FC xnis 22FB xodot 2A00 Xopf 1D54F xopf 1D569 xoplus 2A01 xotime 2A02
        xrArr 27F9 xrarr 27F6 Xscr 1D4B3 xscr 1D4CD xsqcup 2A06 xuplus 2A04 xutri 25B3 xvee 22C1 xwedge 22C0 Yacute DD
        yacute FD YAcy 42F yacy 44F Ycirc 176 ycirc 177 Ycy 42B ycy 44B yen A5 Yfr 1D51C yfr 1D536 YIcy 407 yicy 457
        Yopf 1D550 yopf 1D56A Yscr 1D4B4 yscr 1D4CE YUcy 42E yucy 44E Yuml 178 yuml FF Zacute 179 zacute 17A Zcaron
        17D zcaron 17E Zcy 417 zcy 437 Zdot 17B zdot 17C zeetrf 2128 ZeroWidthSpace 200B Zeta 396 zeta 3B6 Zfr 2128
        zfr 1D537 ZHcy 416 zhcy 436 zigrarr 21DD Zopf 2124 zopf 1D56B Zscr 1D4B5 zscr 1D4CF zwj 200D zwnj 200C
      DATA

      # The names that are references without the semicolon too.
      LEGACY = %w[
        AElig AMP Aacute Acirc Agrave Aring Atilde Auml COPY Ccedil ETH Eacute Ecirc Egrave Euml GT Iacute Icirc
        Igrave Iuml LT Ntilde Oacute Ocirc Ograve Oslash Otilde Ouml QUOT REG THORN Uacute Ucirc Ugrave Uuml Yacute
        aacute acirc acute aelig agrave amp aring atilde auml brvbar ccedil cedil cent copy curren deg divide eacute
        ecirc egrave eth euml frac12 frac14 frac34 gt iacute icirc iexcl igrave iquest iuml laquo lt macr micro middot
        nbsp not ntilde oacute ocirc ograve ordf ordm oslash otilde ouml para plusmn pound quot raquo reg sect shy
        sup1 sup2 sup3 szlig thorn times uacute ucirc ugrave uml uuml yacute yen yuml
      ].to_set.freeze
      LONGEST_LEGACY = LEGACY.map(&:size).max

      # What numeric references in 128..159 mean: windows-1252.
      C1 = "\u20AC\u0081\u201A\u0192\u201E\u2026\u2020\u2021\u02C6\u2030\u0160\u2039\u0152\u008D\u017D\u008F" \
           "\u0090\u2018\u2019\u201C\u201D\u2022\u2013\u2014\u02DC\u2122\u0161\u203A\u0153\u009D\u017E\u0178"

      REFERENCE = /&(?:#[xX](?<hex>\h+);?|#(?<decimal>[0-9]+);?|(?<name>[a-zA-Z][a-zA-Z0-9]*)(?<end>;?)(?<equals>=?))/

      class << self
        # In an attribute, `&copy=1` and `&copyright` are text, not a sign.
        def decode(text, attribute: false)
          return text unless text.include?('&')

          text.gsub(REFERENCE) do |reference|
            match = Regexp.last_match
            if match[:hex] then character(match[:hex].hex)
            elsif match[:decimal] then character(match[:decimal].to_i)
            else named(match, attribute) || reference
            end
          end
        end

        private
          def character(code)
            return C1[code - 0x80] if code.between?(0x80, 0x9F)
            return "\uFFFD" if code.zero? || code > 0x10FFFF || code.between?(0xD800, 0xDFFF)

            [code].pack('U')
          end

          def named(match, attribute)
            name = match[:name]
            return NAMED[name] + match[:equals] if match[:end] == ';' && NAMED.key?(name)

            prefix = [name.size, LONGEST_LEGACY].min.downto(2).lazy.map { |size| name[0, size] }.find { |candidate| LEGACY.include?(candidate) }
            return unless prefix

            rest = "#{name.delete_prefix(prefix)}#{match[:end]}#{match[:equals]}"
            "#{NAMED[prefix]}#{rest}" unless attribute && rest.match?(/\A[a-zA-Z0-9=]/)
          end
      end
    end
  end
end
