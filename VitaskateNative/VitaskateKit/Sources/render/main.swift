import VitaskateUI
import RenderKit
import ScreensA
import ScreensB
import ScreensC
import ScreensW

MainActor.assumeIsolated { renderCatalog(Catalog.all + CatalogA.all + CatalogB.all + CatalogC.all + CatalogW.all) }
