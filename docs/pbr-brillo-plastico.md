# Guía de Diagnóstico: Por qué aparece el "brillo plástico" al portear materiales a PBR

Es un problema muy común al llevar assets de juegos/motores clásicos (flujos *Blinn-Phong* o *Specular-Glossiness*) a un renderizador **PBR Metallic-Roughness** moderno (como Mirai, glTF 2.0, Vulkan PBR, etc.): superficies que deberían ser mates —acero oxidado, hormigón, ladrillo, madera, tela— terminan con manchas especulares blancas y aspecto de plástico barnizado o mojado.

---

## 1. Las 4 causas raíz más frecuentes

### Causa A: El escalar de brillo es un *multiplicador* de textura, no el valor final
En muchos formatos de material (por ejemplo `.bgsm` de Fallout 4, *Specular-Glossiness* de motores DX11, etc.):
- El archivo de material define `smoothness = 0.85..1.0` (o `glossiness = 1.0`).
- Ese número **multiplica** al canal verde de una textura de especular/brillo (p. ej. `_s.dds`, donde el óxido tiene valores `0.15–0.35` y el metal limpio `0.60–0.85`).
- Si el port todavía no enlaza la textura `_s.dds` y usa directamente `roughness = 1.0 - smoothness`, la rugosidad cae a `0.0–0.18` sobre toda la superficie → **efecto plástico/mojado inmediato**.

### Causa B: Cargar mapas de rugosidad/brillo en espacio **sRGB** en lugar de **Lineal**
Este es el error silencioso más frecuente en demos:
- Si una textura de `roughness` (o `_s.dds`) se sube a la GPU con formato `_SRGB`, la GPU aplica `valor^2.2` al muestrear.
- Un hormigón con `roughness = 0.70` en textura se convierte en `0.70^2.2 = 0.456`, y un metal mate `0.55` cae a `0.268`.
- **Regla de oro**: solo `base_color` (albedo) y `emission` van en **sRGB**. `normal`, `roughness`, `metallic`, `ao` y `_s.dds` siempre deben cargarse como **lineales** (`srgb = false`).

### Causa C: Convención invertida (*Glossiness/Smoothness* vs *Roughness*)
- **Glossiness / Smoothness**: `0.0` = totalmente mate, `1.0` = espejo.
- **Roughness**: `0.0` = espejo, `1.0` = totalmente mate.
- Si se pasa un canal de *gloss* directo a `roughness` sin invertir (`1.0 - gloss`), el óxido (`0.2` gloss) se vuelve casi espejo (`0.2` roughness) y el metal pulido se vuelve mate.

### Causa D: `specular_factor` / IBL sin atenuación + falta de mapa de oclusión
- Un dieléctrico real tiene una reflectancia base `F0 ≈ 0.04` (4%). Si un material legacy exporta `specular_mult = 1.0` o superior y se mapea sin escala a PBR, combinado con un cielo/IBL brillante, las superficies en ángulo rasante (Fresnel) reflejan demasiado blanco.
- Además, sin un mapa de normal en espacio correcto (p. ej. BC5 con `Z` reconstruido como `sqrt(max(0, 1 - x² - y²))` y sin invertir el canal verde DX vs OpenGL/Vulkan), la micro-geometría se aplana y los reflejos especulares se ven lisos como plástico.

---

## 2. Checklist rápido de diagnóstico (cuando pasa en una demo)

1. **Verificar formato de textura**: confirmar que `roughness`, `metallic`, `ao` y `normal` se crean con `srgb = false`.
2. **Inspeccionar el escalar sin textura**: si no hay mapa de rugosidad enlazado, ¿el material está dejando `roughness < 0.35` en superficies no vidriadas?
3. **Comprobar inversión de canal**: confirmar si el asset fuente guarda *Gloss/Smoothness* (`1.0 - g`) o *Roughness* (`g`).
4. **Revisar el verde de las normales (`normal.y`)**: formato DirectX (Y hacia abajo, común en juegos de Windows) vs OpenGL/Vulkan (Y hacia arriba). Un eje Y invertido hace que la luz pegue desde abajo y distorsiona los brillos.
5. **Separar materiales especiales**: el vidrio, agua, charcos y metales cromados deben tener su propia ruta (`roughness <= 0.15`, `ior = 1.5`) para que las reglas conservadoras de superficies mates no arruinen los cristales.

---

## 3. Soluciones

### A. Mitigación rápida (sin VRAM ni decodificación extra)
Útil cuando todavía no se enlaza el mapa `_s.dds` / roughness por píxel:

```odin
// BGSM smoothness multiplica el canal verde de _s.dds (promedio ~0.4-0.6 en superficies industriales).
// Escalarlo y fijar un piso conservador evita el aspecto plástico/mojado en acero oxidado y hormigón.
info.roughness       = clamp(1.0 - m.smoothness * 0.55, 0.42, 0.96)
info.specular_factor = clamp(m.specular_mult * 0.65, 0.0, 0.85)
```

Y luego, explícitamente para vidrio/ventanas:
```odin
if is_glass {
    info.roughness       = min(info.roughness, 0.14)
    info.specular_factor = 1.0
    info.ior             = 1.5
}
```

> Implementación de referencia en este proyecto: `plugins/f4/runtime/world.odin` (`get_or_load_material`).

### B. Conversión exacta por píxel (*Specular-Glossiness* `_s.dds` → *Metallic-Roughness* PBR)
Cuando se quiera fidelidad total por píxel (óxido totalmente mate + remaches/bordes pulidos en la misma malla):

1. Leer `_s.dds` en **espacio lineal** (`srgb = false`).
2. Para cada píxel `(R, G)` de `_s.dds` (en Fallout 4 suele venir en **BC5** de 2 canales: `R` = intensidad especular, `G` = *smoothness*):
   - `gloss_px     = G * m.smoothness`
   - `roughness_px = clamp(1.0 - gloss_px, 0.08, 0.98)`
   - `specular_px  = R * m.specular_mult`
3. Subir el canal de `roughness_px` como textura lineal al slot de rugosidad del material PBR (y opcionalmente derivar `metallic` o `specular_factor` desde `specular_px`).

---

## 4. Tabla de referencia rápida de valores físicos PBR (`roughness`)

| Material típico | `roughness` esperado | Notas |
| :--- | :---: | :--- |
| Hormigón, tierra, piedra rugosa, óxido puro | `0.80 – 0.98` | Casi difuso; nunca debe bajar de `0.75` |
| Madera envejecida, pintura industrial mate | `0.60 – 0.85` | Reflejo amplio y suave |
| Acero oxidado / pintado (Corvega, chatarra) | `0.45 – 0.75` | Con `_s.dds`: óxido `~0.85`, metal raspado `~0.35` |
| Plástico semi-brillante / goma nueva | `0.25 – 0.45` | Si tu hormigón cae acá, se verá "plástico" |
| Metal pulido / barniz / superficie mojada | `0.10 – 0.25` | Reflejos nítidos y concentrados |
| Vidrio limpio / agua calma | `0.02 – 0.14` | Requiere `ior ≈ 1.5` (vidrio) o `1.33` (agua) |
