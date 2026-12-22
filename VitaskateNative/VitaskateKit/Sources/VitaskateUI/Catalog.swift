import SwiftUI

/// Het scherm uit dit deel van het pakket met de voorbeeldgegevens uit het ontwerp. De overige staan in CatalogA, B, C en W.
public enum Catalog {
    public static var all: [CatalogEntry] { CatalogEntry.main }
}
