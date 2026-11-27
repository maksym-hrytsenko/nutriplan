import Foundation

/// The bot's sample catalog (`examples/products_seed.csv`) and sample recipes
/// (`scripts/seed_sample_recipes.py` at tag bot-v1). Not real Tesco data: for a first look
/// and for tests. Loaded from Settings → Data, or with `-nutriplanSeedDemo YES`.
public enum SampleData {
    static let catalogCSV = """
    name_cz,brand,measure_domain,package_size,avg_unit_weight_g,price_czk,calories_per_100,protein_per_100,fat_per_100,carbs_per_100,category,aliases
    Vejce M,Tesco,count,10,55,69,143,13,10,1,vejce,"яйця, яйце, eggs"
    Kuřecí prsní řízky,Vodňany,weight,500,,109,110,23,2,0,maso,"куряче філе, курка, chicken breast"
    Kuřecí stehna bez kůže,Vodňany,weight,1000,,159,120,20,4,0,maso,"курячі стегна, chicken thighs"
    Mléko polotučné,Tesco,weight,1000,,24,47,3.4,1.5,4.8,mlecne,"молоко, milk"
    Máslo,Tesco,weight,250,,45,741,0.7,82,0.6,mlecne,"масло вершкове, butter"
    Eidam 30%,Tesco,weight,300,,59,290,26,20,0,mlecne,"сир, cheese"
    Bílý jogurt,Tesco,weight,400,,20,61,3.8,3.2,4.5,mlecne,"йогурт, yogurt"
    Chléb konzumní kmínový,Penam,weight,900,,39,230,7.5,1.5,45,pecivo,"хліб, bread"
    Rýže dlouhozrnná,Tesco,weight,1000,,35,349,7.1,0.7,78,obiloviny,"рис, rice"
    Těstoviny vřetena,Tesco,weight,500,,25,353,12,1.5,71,obiloviny,"макарони, паста, pasta"
    Brambory,Tesco,weight,2500,,49,77,2,0.1,17,zelenina,"картопля, potatoes"
    Cibule žlutá,Tesco,weight,1000,,25,40,1.1,0.1,9.3,zelenina,"цибуля, onion"
    Mrkev,Tesco,weight,1000,,22,41,0.9,0.2,9.6,zelenina,"морква, carrot"
    Rajčata,Tesco,weight,500,,35,18,0.9,0.2,3.9,zelenina,"помідори, томати, tomatoes"
    Paprika červená,Tesco,weight,500,,45,31,1,0.3,6,zelenina,"перець, паприка, bell pepper"
    Česnek,Tesco,count,3,5,15,149,6.4,0.5,33,zelenina,"часник, garlic"
    Olivový olej extra panenský,Tesco,weight,500,,109,884,0,100,0,tuky,"олія, оливкова олія, olive oil"
    Sůl jedlá,Tesco,weight,1000,,15,0,0,0,0,koreni,"сіль, salt"
    Černý pepř mletý,Kotányi,weight,50,,45,251,10,3.3,64,koreni,"чорний перець, black pepper"
    Cukr krystal,Tesco,weight,1000,,25,400,0,0,100,ostatni,"цукор, sugar"
    """

    public static var products: [Product] { ProductCSV.parse(catalogCSV).products }

    /// Sample recipes linked to the sample products by Czech name (ids from `productIDs`).
    public static func recipes(productIDs: [String: Int64]) -> [Recipe] {
        func ing(_ product: String?, _ raw: String, _ quantity: Double, _ unit: String?) -> RecipeIngredient {
            RecipeIngredient(productID: product.flatMap { productIDs[$0] }, nameRaw: raw, quantity: quantity, unitNote: unit)
        }
        return [
            Recipe(title: "Омлет з 3 яєць",
                   instructions: "1. Розбити яйця, посолити, збити виделкою.\n2. Розтопити масло на сковороді.\n3. Вилити яйця, смажити на середньому вогні 3-4 хв до готовності.",
                   tags: "сніданок, швидко",
                   ingredients: [ing("Vejce M", "яйця", 3, "шт"), ing("Máslo", "масло", 15, "г"), ing("Sůl jedlá", "сіль", 2, "г")]),
            Recipe(title: "Курка з рисом і овочами",
                   instructions: "1. Нарізати курку кубиками, обсмажити на олії 7-8 хв.\n2. Додати нарізану цибулю і перець, тушкувати 5 хв.\n3. Зварити рис окремо, подавати разом.",
                   tags: "обід",
                   ingredients: [ing("Kuřecí prsní řízky", "куряче філе", 300, "г"), ing("Rýže dlouhozrnná", "рис", 150, "г"),
                                 ing("Cibule žlutá", "цибуля", 100, "г"), ing("Paprika červená", "перець", 100, "г"),
                                 ing("Olivový olej extra panenský", "олія", 20, "г")]),
            Recipe(title: "Паста з томатами",
                   instructions: "1. Зварити пасту al dente.\n2. Обсмажити часник на олії, додати нарізані томати, тушкувати 10 хв.\n3. Змішати з пастою, посипати тертим сиром.",
                   tags: "вечеря, швидко",
                   ingredients: [ing("Těstoviny vřetena", "паста", 200, "г"), ing("Rajčata", "томати", 300, "г"),
                                 ing("Česnek", "часник", 1, "зубчик"), ing("Olivový olej extra panenský", "олія", 15, "г"),
                                 ing("Eidam 30%", "сир", 40, "г"), ing(nil, "базилік", 1, "пучок")]),
        ]
    }
}
