import Foundation

/// A display name followed by optional spellings used on Danish card statements.
/// Keep words separate from city names and order IDs. The first field is also
/// the stable name used for optional, user-created merchant rules.
struct Merchant {
    let name: String
    let category: Category
    var ruleKey: String { "merchant|" + name }

    private struct Entry {
        let merchant: Merchant
        let words: [String]
    }

    private static func words(_ value: String) -> [String] {
        let folded = value.folding(options: [.diacriticInsensitive, .widthInsensitive],
                                   locale: Locale(identifier: "da_DK"))
            .lowercased().replacingOccurrences(of: "+", with: " plus ")
            .replacingOccurrences(of: "ø", with: "o")
            .replacingOccurrences(of: "æ", with: "ae")
        return Category.normalize(folded).split(separator: " ").map(String.init)
    }

    // Index once. Each token only needs comparisons with names starting with it.
    private static let index: [String: [Entry]] = {
        var result: [String: [Entry]] = [:]
        for (category, names) in directory {
            for line in names.split(separator: "\n") {
                let aliases = line.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }
                guard let name = aliases.first else { continue }
                let merchant = Merchant(name: name, category: category)
                for alias in aliases {
                    let tokens = words(alias)
                    if let first = tokens.first {
                        result[first, default: []].append(Entry(merchant: merchant, words: tokens))
                    }
                }
            }
        }
        return result
    }()

    static func match(_ description: String) -> Merchant? {
        var tokens = words(description)
        // Some terminals append the branch number without a separator.
        for i in tokens.indices {
            let prefix = tokens[i].prefix(while: { $0.isLetter })
            let number = tokens[i].dropFirst(prefix.count)
            if (2...6).contains(number.count), number.allSatisfy({ $0.isNumber }),
               ["netto", "lidl", "fotex", "bilka", "kvickly", "meny", "matas", "jysk", "shell"].contains(String(prefix)) {
                tokens[i] = String(prefix)
            }
        }
        var best: Entry?
        for i in tokens.indices {
            guard let entries = index[tokens[i]] else { continue }
            for entry in entries where entry.words.count > (best?.words.count ?? 0) {
                guard tokens[i...].starts(with: entry.words) else { continue }
                best = entry
            }
        }
        return best?.merchant
    }

    static let directory: [(Category, String)] = [
        (.groceries, """
        Netto
        Føtex|Foetex
        Bilka|Bilkatogo
        REMA 1000|Rema1000
        Lidl
        SuperBrugsen|Super Brugsen
        Dagli'Brugsen|Daglibrugsen
        LokalBrugsen
        Brugsen
        Kvickly
        Coop 365discount|365discount|365 discount|Coop365|Coop 365
        Coop
        Fakta
        Coop Mad
        Irma
        MENY
        SPAR|EuroSpar
        Min Købmand|Min koebmand
        Let-Køb|Letkoeb
        Løvbjerg|Loevbjerg
        ABC Lavpris
        ALDI
        Bazar Vest
        Nemlig.com|Nemlig
        Aarstiderne|Årstiderne
        HelloFresh|Hello Fresh
        RetNemt|Ret Nemt
        Skagenfood|Skagen Food
        Måltidskassen
        Too Good To Go|TooGoodToGo
        Wolt Market
        7-Eleven|7eleven|Seven Eleven
        Salling Super
        Hjem-IS|Hjemis
        Slagter Stiller
        Slagter Munch
        Hasseris Bageri
        GuldBageren
        Lagkagehuset
        KonditorBager
        Bageriet På Torvet
        Fleggaard
        Calle Grenz Shop|Calle Grenzhandel
        Otto Duborg
        Poetzsch
        EDEKA
        REWE
        Kaufland
        Carrefour
        Tesco
        Sainsbury's|Sainsburys
        Mercadona
        ICA Nära|ICA Supermarket|ICA Maxi
        Willys
        """),
        (.dining, """
        Wolt
        Just Eat|JustEat
        Uber Eats|UberEats
        Foodora
        Hungry.dk
        OrderYOYO
        McDonald's|McDonalds|Mc Donalds
        Burger King|BurgerKing
        Sunset Boulevard|Sunset BLVD
        Carl's Jr|Carls Jr
        KFC|Kentucky Fried Chicken
        Subway
        Domino's Pizza|Dominos Pizza
        Pizza Hut
        Max Burgers
        The Burger Concept
        Burger Boom
        Grillen Burgerbar|Grillen Burger
        Gasoline Grill
        JAGGER Fast Food
        Halifax Burgers|Halifax Burger
        The Burger Shack
        Dalle Valle
        Restaurant Flammen|Flammen Aalborg
        Jensen's Bøfhus|Jensens Bøfhus|Jensens Boefhus
        Bone's|Bones Restaurant|Bones Aalborg
        Café Vivaldi
        Café Vi2
        Café Peace
        Café Ministeriet
        Café Penny Lane|Penny Lane Aalborg
        Café Spiret
        Café Luna
        Café Klostertorvet
        Aalborg Streetfood|Aalborg Street Food
        Restaurant Fusion
        Restaurant Applaus
        Restaurant Tabu
        Restaurant Nam
        Restaurant Bühlmann
        Søgaards Bryghus|Søgaards Bryghus Aalborg
        SanGiovanni|San Giovanni Aalborg
        SushiMania|Sushi Mania
        Sushi Springtime
        Sticks'n'Sushi|Sticksnsushi
        SushiSushi
        Karma Sushi
        Catch Sushi
        Letz Sushi
        King Buffet
        D'Angelo
        Pizza Venedig
        Gorm's Pizza|Gorms Pizza
        Frankies Pizza
        Pizza Day and Night
        Pincho Nation|PinchoNation
        Madklubben
        Hanzō
        O'Learys|OLearys
        Joe & The Juice|Joe and the Juice
        Espresso House|EspressoHouse
        Starbucks
        The Coffee Collective|Coffee Collective
        Baresso
        Original Coffee
        Riccos Kaffebar
        Emmerys
        Paradis Is
        Frellsen
        Peter Beier
        The Old Irish Pub|Old Irish Pub
        Heidi's Bier Bar|Heidis Bier Bar
        """),
        (.travel, """
        Rejsekort|Rejse kort
        DSB|Danske Statsbaner
        Nordjyllands Trafikselskab|NT Billet|NT Billetter|NT Rejser
        Nordjyske Jernbaner
        Midttrafik
        Sydtrafik
        FynBus|Fyn Bus
        Movia
        DOT Billetter|Din Offentlige Transport
        Metro Service
        Aarhus Letbane
        Odense Letbane
        GoCollective|Go Collective
        Arriva Tog
        FlixBus|Flix Bus
        Kombardo Expressen|Kombardoexpressen
        Molslinjen|Mols Linien
        Bornholmslinjen
        Samsølinjen
        Læsøfærgen
        Øresundsbron|Øresundsbroen
        Storebælt
        Brobizz|Bro Bizz
        ØresundPAY
        Færdselsstyrelsen
        Aalborg Taxi|Aalborg Taxa
        Dantaxi|Dan Taxi
        Taxi 4x27|Taxi 4 x 27
        Taxa 4x35|Taxa 4 x 35
        Viggo Taxi
        Uber|Uber Trip
        Bolt.eu|Bolt Ride
        Donkey Republic
        Voi Technology|Voi Scooters
        Lime Ride|LimeBike
        Tier Mobility
        GoMore|Go More
        GreenMobility
        SHARE NOW
        EasyPark|Easy Park
        ParkMan|Park Man
        APCOA|APCOA Flow
        Q-Park|Qpark
        ParkZone
        OnePark
        EuroPark
        ParkOne
        City Parkeringsservice
        Aalborg Parkering
        Circle K|CircleK
        Q8
        Shell
        INGO
        Uno-X|UnoX
        OK Benzin|OK Tank|OK Amba|OK Mobilbetaling|OK Lade
        F24
        Oil! Tank|Oil Tankstation
        Go'on|Goon Tank
        Clever
        E.ON Drive|Eon Drive
        Tesla Supercharger|Tesla Charging|Tesla Supercharging
        IONITY
        Spirii
        Monta Charge|Monta ApS
        Norlys Opladning|Norlys Ladestander
        Recharge Denmark
        Uno-X Mobility
        Wash World|WashWorld
        WashMe
        Dansk Bilvask
        Quickpoint
        Euromaster
        Super Dæk Service|Superdaek
        Dækpartner
        Din Bilpartner
        AutoMester
        Mekonomen
        Autobutler
        Autodoc
        Applus Bilsyn
        DEKRA Bilsyn
        FDM
        Jysk Automobilservice
        Falck Vejhjælp
        Viking Assistance
        """),
        (.housing, """
        Himmerland Boligforening
        Plus Bolig|PlusBolig
        ALABU Bolig
        Vivabolig
        Nørresundby Boligselskab
        Lejerbo
        Boligkontoret Danmark
        Boligforeningen AAB
        Boligforeningen 3B
        DAB Bolig
        KAB Bolig
        DEAS
        Balder Danmark
        Heimstaden
        Newsec
        CEJ Ejendomsadministration
        BoligPortal
        Realkredit Danmark
        Nordea Kredit
        Totalkredit
        Nykredit Realkredit
        Jyske Realkredit
        """),
        (.bills, """
        Aalborg Forsyning
        Aalborg Vand
        Aalborg Varme
        Nordværk
        Frederikshavn Forsyning
        Hjørring Vandselskab
        Brønderslev Forsyning
        Mariagerfjord Vand
        Himmerland El
        Norlys|Norlys Energi|Nordlys El
        Energi Fyn
        N1 A/S
        Andel Energi|AndelEnergi
        Ørsted
        EWII
        OK El
        Vindstød
        NRGi
        Aura El|Aura Energi
        Energi Danmark
        Jysk Energi
        Elforbundet
        Nettopower|Netto Power
        Modstrøm
        Velkommen Energi
        Gasel
        Energi Ikast
        Verdo
        Kredsløb
        HOFOR
        Aarhus Vand
        TREFOR
        DIN Forsyning
        Evida
        Aalborg Kloak
        YouSee|You See
        Telenor
        Telmore
        Telia
        CBB Mobil|CBBmobil
        3 Mobil|3 Danmark|Hi3G|Hi 3G
        OiSTER
        Greentel
        eesy
        Lebara
        Lycamobile
        Call Me|CallMe
        DukaTALE
        Flexii
        OK Mobil
        Waoo
        Fastspeed|Fast Speed
        Hiper
        TDC NET|TDC Erhverv
        Altibox
        Bolignet Aarhus
        Dansk Kabel TV
        Stofa
        Fibia
        GlobalConnect
        Jetnet
        Boxer TV
        Allente
        Verisure
        G4S
        """),
        (.insurance, """
        Tryg|Tryg Forsikring
        Alka
        Topdanmark
        Alm. Brand|Alm Brand Forsikring
        If Skadeforsikring|If Forsikring
        Gjensidige
        LB Forsikring
        Lærerstandens Brandforsikring
        Bauta Forsikring
        Runa Forsikring
        GF Forsikring
        Købstædernes Forsikring
        Himmerland Forsikring
        Privatsikring
        Codan
        Popermo
        FDM Forsikring
        Sygeforsikringen Danmark
        Europæiske ERV
        Gouda Rejseforsikring
        Dansk Boligforsikring
        """),
        (.shopping, """
        IKEA
        JYSK
        Salling
        Magasin du Nord|Magasin.dk
        Normal
        Flying Tiger|Flying Tiger Copenhagen|Tiger Stores
        Søstrene Grene|Soestrene Grene
        Bahne
        Imerco
        Kop & Kande|Kop og Kande
        Illums Bolighus
        ILVA
        Bolia
        BoConcept
        Daells Bolighus
        Sinnerup
        My Home Møbler
        Møbelkompagniet
        HAY House
        Plantorama
        Plantasjen
        BilligBlomst
        Interflora
        Euroflorist
        Harald Nyborg
        Jem & Fix|Jem og Fix
        Biltema
        Bauhaus
        Silvan
        XL-BYG|XLByg
        STARK
        Bygma
        Davidsen Tømmerhandel|Davidsen Shop
        10-4 Byggemarked
        Thansen|T Hansen
        Carl Ras
        WATTOO
        LavprisVVS
        BilligVVS
        VVS Eksperten
        Flügger
        Røverkøb
        Bog & idé|Bog og ide|Bogide
        Arnold Busck
        Saxo.com|Saxo Boghandel
        WilliamDam
        BR Legetøj|Fætter BR
        Kids Coolshop
        LEGO|Legoshop
        Panduro
        Hobbii
        Amazon|AMZN MKTP|AMZN Marketplace|Amazon EU|Amazon.de|Amazon.co.uk
        eBay
        AliExpress|Ali Express
        Temu
        Etsy
        Wish.com
        Fruugo
        Coolshop|Cool Shop
        CDON
        DBA.dk|Den Blå Avis
        Trendsales
        Vinted
        Lauritz.com
        PostNord
        GLS Denmark|GLS PakkeShop
        DAO365|DAO Pakke
        Bring Danmark
        DHL Express
        UPS Denmark
        FedEx
        Lomax
        Lyreco
        """),
        (.electronics, """
        Elgiganten|El Giganten
        POWER|Power.dk
        Proshop|Pro Shop
        Computersalg|Computer Salg
        Komplett
        Føniks Computer|FøniksComputer|FComputer
        Dustin
        AV-Cables|AVCables
        AV-Connection
        HiFi Klubben|HiFiKlubben
        Humac
        Apple Store|Apple Online Store
        Samsung Electronics|Samsung Shop
        Xiaomi Store
        OnePlus
        Lenovo
        Dell Technologies
        Logitech
        Razer
        Corsair
        SteelSeries
        Caseking
        MaxGaming
        Shark Gaming|SharkGaming
        MM Vision|MMVision
        Topdata
        Refurbed
        Swappie
        GreenMind
        MyTrendyPhone
        Mobilcovers
        WhiteAway
        Skousen
        Punkt1|Punkt 1
        Wupti
        NetOnNet
        Kjell & Company
        Ubiquiti
        """),
        (.clothes, """
        Zalando|Zalando Lounge|Zalando Payments|Zalando Outlets
        H&M|HM.com|Hennes Mauritz
        ZARA
        Boozt|Booztlet
        About You|AboutYou
        ASOS
        SHEIN
        Bestseller
        Jack & Jones
        Vero Moda
        Selected Homme|Selected Femme
        ONLY & Sons|Only Stores
        Pieces Accessories
        Name It
        Vila Clothes
        ONLY Play
        Kaufmann
        Tøjeksperten
        Wagner Menswear
        Shaping New Tomorrow
        Uniqlo
        COS Stores
        Weekday
        Monki
        Levi's|Levis Store
        Ganni
        Samsøe Samsøe
        Nike
        Adidas
        Puma
        New Balance
        JD Sports
        Sport 24|Sport24
        Sportmaster
        Intersport
        Stadium
        Eventyrsport
        Spejder Sport
        Friluftsland
        ECCO
        Skoringen
        Deichmann
        Skechers
        Hummel
        Miinto
        Bonprix
        Lindex
        """),
        (.services, """
        Netflix
        Spotify
        Disney+|DisneyPlus|Disney
        HBO Max|HBOMax|HBO Nordic|Max.com
        Viaplay
        TV 2 Play|TV2 Play|TV2Play
        YouTube Premium|YouTube Music|Google YouTube|YT Premium
        Amazon Prime|AMZN Prime|Prime Video|Amazon Prime Video
        Apple TV+|Apple TV
        Apple Music
        Apple One
        iCloud|iCloud+
        SkyShowtime|Sky Showtime
        Crunchyroll
        Discovery+|DiscoveryPlus
        Dplay
        Paramount+|ParamountPlus
        BritBox
        MUBI
        C More
        Podimo
        Mofibo
        Saxo Premium
        BookBeat
        Nextory
        Storytel
        Audible
        Tidal
        Deezer
        SoundCloud
        Twitch Interactive|Twitch.tv
        Patreon
        Discord Nitro|Discord.com
        Microsoft 365|Microsoft Office 365|MSFT 365
        Xbox Game Pass|Xbox GamePass|Microsoft Game Pass
        PlayStation Plus|PS Plus
        Nintendo Switch Online
        Google One
        Google Workspace
        Dropbox
        OneDrive
        Adobe
        Canva
        Figma
        Notion Labs
        OpenAI|ChatGPT|Chat GPT|Open AI
        Anthropic|Claude.ai
        GitHub
        JetBrains
        DigitalOcean
        Hetzner
        Cloudflare
        Amazon Web Services|AWS EMEA
        Simply.com
        One.com|onecom
        DK Hostmaster|Punktum DK
        Namecheap
        GoDaddy
        NordVPN
        ProtonVPN|Proton AG
        Surfshark
        Mullvad
        1Password
        Bitwarden
        Plex Pass
        Nordjyske Medier|Nordjyske Stiftstidende
        Politiken
        Berlingske
        Jyllands-Posten
        Information.dk
        Zetland
        Ekstra Bladet
        Børsen
        Wolt+|WoltPlus
        """),
        (.leisure, """
        Steam|SteamPowered|Steam Games|SteamPurchase|Steam Purchase|Valve Software|Steamgames
        PlayStation|PlayStationNetwork|PSN Store|Sony Interactive Entertainment
        Nintendo|Nintendo eShop
        Xbox|Microsoft Xbox
        Epic Games|EpicGames
        GOG.com|GOG Sp z o o
        Humble Bundle|HumbleBundle
        Fanatical
        Green Man Gaming
        CDKeys|CD Keys
        Instant Gaming
        Battle.net|Blizzard Entertainment|Activision Blizzard
        Riot Games|RiotGames
        Ubisoft
        EA Games|Electronic Arts
        Rockstar Games
        Square Enix|SquareEnix|Mog Station
        Bandai Namco
        Minecraft|Mojang
        Roblox
        Supercell
        Grinding Gear Games
        Warhammer|Games Workshop
        Faraos Cigarer
        Nordisk Film|Nordisk Film Biografer|NFBIO
        Biocity
        CinemaxX
        Vue Cinema
        Biffen Aalborg
        Kino.dk
        Ticketmaster|Ticket Master
        Billetlugen
        Billetto
        Billetten.dk
        Place2Book
        Eventim
        Musikkens Hus
        Aalborg Kongres & Kultur Center|AKKC
        Aalborg Teater
        Aalborg Zoo
        Aalborg Håndbold
        AaB Sport
        Fårup Sommerland|Faarup Sommerland
        Djurs Sommerland
        Legoland
        LEGO House
        Tivoli Friheden
        Tivoli A/S|Tivoli København
        Bakken Klampenborg
        Jesperhus
        Lalandia
        Den Blå Planet
        Randers Regnskov
        Nordsøen Oceanarium
        Kunsten Aalborg
        ARoS
        DGI Huset
        Maximum Aalborg
        Bowl'n'Fun
        Action House
        """),
        (.care, """
        Matas
        Med24
        Apopro
        Webapoteket
        Apoteket
        Apotekeren
        Apotek online
        DinApoteker
        Helsebixen
        Helsam
        Luxplus
        Cocopanda
        NiceHair
        Lyko
        Sephora
        Beautycos
        Rituals
        The Body Shop
        Synoptik
        Louis Nielsen
        Profil Optik
        Smarteyes
        Thiele
        Specsavers
        Lensway
        tandlægen.dk
        Godt Smil
        ORIS Tandlægerne
        Colosseum Tandlægerne
        Aleris
        PureGym|Fitness World|FitnessWorld
        FitnessX|Fitness X
        SATS Fitness|SATS Danmark
        Loop Fitness
        Fit & Sund|Fit og Sund
        Haraldslund Vand
        Fitness United
        Bodylab
        Myprotein
        """),
        (.pets, """
        Maxi Zoo|MaxiZoo
        Petworld
        Zooplus
        ZooRoyal
        Petlux
        Dogman
        Plantorama Dyrecenter
        Agria Dyreforsikring
        Evidensia
        AniCura
        VetGruppen
        FirstVet
        Dyrenes Beskyttelse
        """),
        (.holidays, """
        Airbnb|Air BnB
        Booking.com|BKG Hotel
        Hotels.com
        Expedia
        Agoda
        Hostelworld
        Trivago
        Momondo
        Trip.com
        TUI Danmark|TUI Nordic
        Spies Rejser
        Apollo Rejser
        Sunweb
        Bravo Tours
        Århus Charter|Aarhus Charter
        Albatros Travel
        SAS Scandinavian Airlines|SAS Airlines|Scandinavian Airlines|SAS DK
        Norwegian|Norwegian Air
        Ryanair
        easyJet
        Wizz Air
        KLM
        Lufthansa
        British Airways
        Air France
        Turkish Airlines
        Emirates
        Finnair
        Icelandair
        Singapore Airlines
        Qatar Airways
        Aalborg Lufthavn|Aalborg Airport
        Billund Lufthavn|Billund Airport
        Københavns Lufthavne|Copenhagen Airport
        DFDS
        Stena Line|StenaLine
        Color Line
        Fjord Line
        Scandic
        Comwell
        Cabinn
        Zleep Hotels
        Wakeup Copenhagen
        Radisson
        Marriott
        Hilton
        Best Western
        Danhostel
        First Hotels
        Nordic Choice Hotels
        Strawberry Hotels
        Motel One
        Novasol
        DanCenter
        Sol og Strand
        Feriepartner
        Europcar
        Hertz
        Sixt
        Avis Biludlejning|Avis Rent A Car
        Budget Rent A Car
        Enterprise Rent A Car
        """)
    ]
}
