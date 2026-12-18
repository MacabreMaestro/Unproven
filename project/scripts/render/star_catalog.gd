class_name StarCatalog
extends RefCounted
## The night sky: Earth's own, the same on every world (the one thing not made from the world's
## seed). Bright stars from a fixed table (positions and colours of the real stars, typed from
## memory, so good to a fraction of a degree), lines between the stars of the well-known
## constellations, and a few thousand faint stars made the same way every time, crowded along the
## band of the Milky Way.
##
## Baked once into two pictures for sky.gdshader:
##   - the star map: the sky by right ascension (x) and declination (y) in cells; each cell holds
##     its brightest star: where in the cell (r, g), how bright (b), what colour (a);
##   - the line map: the constellation lines, soft, in the same layout.
## Stars within POLE_CAP of a celestial pole (Polaris...) are drawn from a short list instead, as
## the cells there are too narrow.
##
## To add stars or lines: append to STARS (name, right ascension in hours, declination in degrees,
## visual magnitude, B-V colour index) and LINES (pairs of names).

const MAP_SIZE := Vector2i(1024, 512)    # cells of the star map: 0.35 degrees
const LINE_MAP_SIZE := Vector2i(2048, 1024)
const POLE_CAP := 80.0                   # degrees of declination from which stars go in the short list
const FAINT_STARS := 4000
const FAINTEST := 6.8                    # magnitude that counts as 0 brightness in the map

## name, right ascension (hours), declination (degrees), magnitude, B-V
const STARS := [
	# Orion
	["Betelgeuse", 5.919, 7.407, 0.45, 1.85], ["Rigel", 5.242, -8.202, 0.18, -0.03],
	["Bellatrix", 5.419, 6.350, 1.64, -0.22], ["Mintaka", 5.533, -0.299, 2.23, -0.22],
	["Alnilam", 5.604, -1.202, 1.69, -0.18], ["Alnitak", 5.679, -1.943, 1.77, -0.21],
	["Saiph", 5.796, -9.670, 2.09, -0.18], ["Meissa", 5.585, 9.934, 3.39, -0.18],
	# Canis Major, Canis Minor, Lepus, Columba
	["Sirius", 6.752, -16.716, -1.46, 0.0], ["Mirzam", 6.378, -17.956, 1.98, -0.24],
	["Adhara", 6.977, -28.972, 1.50, -0.21], ["Wezen", 7.140, -26.393, 1.83, 0.68],
	["Aludra", 7.402, -29.303, 2.45, -0.08], ["Furud", 6.338, -30.063, 3.02, -0.16],
	["Procyon", 7.655, 5.225, 0.34, 0.42], ["Gomeisa", 7.453, 8.289, 2.89, -0.09],
	["Arneb", 5.546, -17.822, 2.58, 0.21], ["Nihal", 5.471, -20.759, 2.84, 0.82],
	["Phact", 5.661, -34.074, 2.65, -0.12], ["Wazn", 5.849, -35.768, 3.12, 1.16],
	# Gemini
	["Castor", 7.577, 31.888, 1.58, 0.03], ["Pollux", 7.755, 28.026, 1.14, 1.00],
	["Alhena", 6.629, 16.399, 1.93, 0.0], ["Mebsuta", 6.732, 25.131, 2.98, 1.40],
	["Tejat", 6.383, 22.514, 2.88, 1.64], ["Propus", 6.248, 22.507, 3.28, 1.60],
	["Wasat", 7.335, 21.982, 3.53, 0.34],
	# Taurus and the Pleiades
	["Aldebaran", 4.599, 16.509, 0.87, 1.54], ["Elnath", 5.438, 28.608, 1.65, -0.13],
	["Tianguan", 5.627, 21.143, 3.00, -0.19], ["Ain", 4.477, 19.180, 3.53, 1.01],
	["Prima Hyadum", 4.330, 15.628, 3.65, 0.99], ["Secunda Hyadum", 4.382, 17.543, 3.76, 0.98],
	["Lambda Tauri", 4.011, 12.490, 3.47, -0.12],
	["Alcyone", 3.791, 24.105, 2.87, -0.09], ["Atlas", 3.819, 24.053, 3.62, -0.07],
	["Electra", 3.749, 24.113, 3.70, -0.11], ["Maia", 3.763, 24.368, 3.87, -0.07],
	["Merope", 3.772, 23.948, 4.18, -0.06], ["Taygeta", 3.754, 24.467, 4.30, -0.11],
	# Auriga
	["Capella", 5.278, 45.998, 0.08, 0.80], ["Menkalinan", 5.992, 44.948, 1.90, 0.03],
	["Mahasim", 5.995, 37.213, 2.62, -0.08], ["Hassaleh", 4.950, 33.166, 2.69, 1.53],
	["Almaaz", 5.033, 43.823, 2.99, 0.54], ["Haedus", 5.041, 41.076, 3.75, 1.22],
	# Perseus, Cassiopeia, Andromeda, Pegasus, Aries, Triangulum
	["Mirfak", 3.405, 49.861, 1.79, 0.48], ["Algol", 3.136, 40.956, 2.12, -0.05],
	["Zeta Persei", 3.902, 31.884, 2.85, 0.12], ["Epsilon Persei", 3.964, 40.010, 2.89, -0.18],
	["Delta Persei", 3.715, 47.788, 3.01, -0.13], ["Gamma Persei", 3.080, 53.506, 2.93, 0.70],
	["Miram", 2.845, 55.896, 3.76, 1.68],
	["Schedar", 0.675, 56.537, 2.24, 1.17], ["Caph", 0.153, 59.150, 2.28, 0.34],
	["Gamma Cassiopeiae", 0.945, 60.717, 2.47, -0.15], ["Ruchbah", 1.430, 60.235, 2.68, 0.13],
	["Segin", 1.907, 63.670, 3.37, -0.15],
	["Alpheratz", 0.140, 29.091, 2.06, -0.11], ["Mirach", 1.162, 35.621, 2.05, 1.58],
	["Almach", 2.065, 42.330, 2.10, 1.37], ["Delta Andromedae", 0.655, 30.861, 3.27, 1.28],
	["Markab", 23.079, 15.205, 2.49, -0.04], ["Scheat", 23.063, 28.083, 2.42, 1.67],
	["Algenib", 0.220, 15.184, 2.83, -0.23], ["Enif", 21.736, 9.875, 2.39, 1.52],
	["Homam", 22.691, 10.831, 3.40, -0.09], ["Matar", 22.717, 30.221, 2.94, 0.86],
	["Biham", 22.170, 6.198, 3.53, 0.08],
	["Hamal", 2.120, 23.462, 2.00, 1.15], ["Sheratan", 1.911, 20.808, 2.64, 0.13],
	["Mesarthim", 1.892, 19.294, 3.88, -0.04],
	["Mothallah", 1.885, 29.579, 3.41, 0.49], ["Beta Trianguli", 2.159, 34.987, 3.00, 0.14],
	# Ursa Major, Ursa Minor, Draco, Cepheus
	["Dubhe", 11.062, 61.751, 1.79, 1.07], ["Merak", 11.031, 56.382, 2.37, -0.02],
	["Phecda", 11.897, 53.695, 2.44, 0.0], ["Megrez", 12.257, 57.033, 3.31, 0.08],
	["Alioth", 12.900, 55.960, 1.77, -0.02], ["Mizar", 13.399, 54.925, 2.27, 0.02],
	["Alkaid", 13.792, 49.313, 1.86, -0.19], ["Muscida", 8.504, 60.718, 3.36, 0.85],
	["Tania Australis", 10.372, 41.499, 3.06, 1.60], ["Talitha", 8.987, 48.042, 3.14, 0.19],
	["Polaris", 2.530, 89.264, 1.98, 0.60], ["Kochab", 14.845, 74.156, 2.08, 1.47],
	["Pherkad", 15.345, 71.834, 3.05, 0.05], ["Yildun", 17.537, 86.586, 4.35, 0.02],
	["Epsilon Ursae Minoris", 16.766, 82.037, 4.21, 0.89], ["Zeta Ursae Minoris", 15.734, 77.795, 4.32, 0.04],
	["Eta Ursae Minoris", 16.292, 75.755, 4.95, 0.37],
	["Eltanin", 17.943, 51.489, 2.24, 1.52], ["Rastaban", 17.507, 52.301, 2.79, 0.98],
	["Grumium", 17.892, 56.873, 3.75, 1.18], ["Altais", 19.209, 67.661, 3.07, 1.00],
	["Zeta Draconis", 17.146, 65.715, 3.17, -0.12], ["Eta Draconis", 16.400, 61.514, 2.74, 0.91],
	["Edasich", 15.415, 58.966, 3.29, 1.16], ["Thuban", 14.073, 64.376, 3.65, -0.05],
	["Kappa Draconis", 12.558, 69.788, 3.87, -0.13], ["Giausar", 11.523, 69.331, 3.84, 1.62],
	["Alderamin", 21.310, 62.586, 2.45, 0.26], ["Alfirk", 21.478, 70.561, 3.23, -0.22],
	["Errai", 23.656, 77.632, 3.21, 1.03], ["Iota Cephei", 22.828, 66.201, 3.50, 1.05],
	["Zeta Cephei", 22.181, 58.201, 3.35, 1.57],
	# Bootes, Corona Borealis, Hercules, Lyra, Cygnus, Aquila, Delphinus, Ophiuchus, Serpens
	["Arcturus", 14.261, 19.182, -0.05, 1.23], ["Izar", 14.750, 27.074, 2.37, 0.97],
	["Muphrid", 13.911, 18.398, 2.68, 0.58], ["Seginus", 14.535, 38.308, 3.03, 0.19],
	["Nekkar", 15.032, 40.391, 3.50, 0.96], ["Delta Bootis", 15.258, 33.315, 3.47, 0.95],
	["Alphecca", 15.578, 26.715, 2.23, -0.02], ["Nusakan", 15.464, 29.106, 3.68, 0.28],
	["Gamma Coronae Borealis", 15.713, 26.296, 3.84, 0.0], ["Theta Coronae Borealis", 15.549, 31.359, 4.14, -0.13],
	["Delta Coronae Borealis", 15.827, 26.068, 4.63, 0.80], ["Epsilon Coronae Borealis", 15.960, 26.878, 4.15, 1.23],
	["Zeta Herculis", 16.688, 31.603, 2.81, 0.65], ["Eta Herculis", 16.715, 38.922, 3.48, 0.92],
	["Pi Herculis", 17.251, 36.809, 3.16, 1.44], ["Epsilon Herculis", 17.005, 30.926, 3.92, -0.01],
	["Kornephoros", 16.504, 21.490, 2.78, 0.94], ["Rasalgethi", 17.244, 14.390, 3.48, 1.44],
	["Sarin", 17.250, 24.839, 3.14, 0.08],
	["Vega", 18.616, 38.784, 0.03, 0.0], ["Sheliak", 18.835, 33.363, 3.52, 0.0],
	["Sulafat", 18.982, 32.690, 3.24, -0.05], ["Zeta Lyrae", 18.746, 37.605, 4.36, 0.19],
	["Delta Lyrae", 18.908, 36.899, 4.30, 1.68], ["Epsilon Lyrae", 18.739, 39.670, 4.60, 0.18],
	["Deneb", 20.690, 45.280, 1.25, 0.09], ["Sadr", 20.370, 40.257, 2.23, 0.67],
	["Aljanah", 20.770, 33.970, 2.48, 1.03], ["Delta Cygni", 19.750, 45.131, 2.87, -0.03],
	["Albireo", 19.512, 27.960, 3.08, 1.13], ["Zeta Cygni", 21.216, 30.227, 3.21, 0.99],
	["Eta Cygni", 19.938, 35.083, 3.89, 1.02], ["Iota Cygni", 19.495, 51.730, 3.79, 0.14],
	["Kappa Cygni", 19.285, 53.368, 3.80, 0.95],
	["Altair", 19.846, 8.868, 0.76, 0.22], ["Tarazed", 19.771, 10.613, 2.72, 1.52],
	["Alshain", 19.922, 6.407, 3.71, 0.86], ["Okab", 19.090, 13.863, 2.99, 0.01],
	["Delta Aquilae", 19.425, 3.115, 3.36, 0.32], ["Lambda Aquilae", 19.104, -4.882, 3.44, -0.09],
	["Theta Aquilae", 20.188, -0.821, 3.23, -0.07],
	["Sualocin", 20.661, 15.912, 3.77, -0.06], ["Rotanev", 20.626, 14.595, 3.63, 0.44],
	["Gamma Delphini", 20.777, 16.124, 3.87, 1.04], ["Delta Delphini", 20.724, 15.075, 4.43, 0.32],
	["Aldulfin", 20.554, 11.303, 4.03, -0.13],
	["Rasalhague", 17.582, 12.560, 2.08, 0.15], ["Sabik", 17.173, -15.725, 2.43, 0.06],
	["Zeta Ophiuchi", 16.619, -10.567, 2.56, 0.02], ["Yed Prior", 16.239, -3.694, 2.75, 1.58],
	["Cebalrai", 17.725, 4.567, 2.77, 1.16], ["Kappa Ophiuchi", 16.961, 9.375, 3.20, 1.15],
	["Yed Posterior", 16.305, -4.692, 3.24, 0.96], ["Unukalhai", 15.738, 6.426, 2.63, 1.17],
	# Leo, Cancer, Virgo, Corvus, Crater, Hydra, Canes Venatici, Coma
	["Regulus", 10.140, 11.967, 1.36, -0.11], ["Denebola", 11.818, 14.572, 2.14, 0.09],
	["Algieba", 10.333, 19.842, 2.08, 1.15], ["Zosma", 11.235, 20.524, 2.56, 0.12],
	["Chertan", 11.237, 15.430, 3.33, 0.0], ["Ras Elased Australis", 9.764, 23.774, 2.98, 0.81],
	["Adhafera", 10.278, 23.417, 3.43, 0.31], ["Eta Leonis", 10.122, 16.763, 3.48, -0.03],
	["Rasalas", 9.879, 26.007, 3.88, 1.22],
	["Tarf", 8.275, 9.186, 3.52, 1.48], ["Asellus Australis", 8.745, 18.154, 3.94, 1.08],
	["Asellus Borealis", 8.721, 21.469, 4.66, 0.02], ["Acubens", 8.975, 11.858, 4.25, 0.14],
	["Spica", 13.420, -11.161, 0.97, -0.23], ["Porrima", 12.694, -1.449, 2.74, 0.36],
	["Vindemiatrix", 13.036, 10.959, 2.85, 0.93], ["Minelauva", 12.927, 3.397, 3.38, 1.58],
	["Heze", 13.578, -0.596, 3.37, 0.11], ["Zavijava", 11.845, 1.765, 3.61, 0.55],
	["Gienah", 12.263, -17.542, 2.59, -0.11], ["Kraz", 12.573, -23.397, 2.65, 0.89],
	["Algorab", 12.498, -16.515, 2.95, -0.05], ["Minkar", 12.169, -22.620, 3.00, 1.33],
	["Alphard", 9.460, -8.659, 1.98, 1.44], ["Cor Caroli", 12.934, 38.318, 2.89, -0.12],
	["Diadem", 13.166, 17.529, 4.32, 0.45],
	# Scorpius, Sagittarius, Libra, Capricornus, Aquarius, Piscis Austrinus, Cetus, Eridanus
	["Antares", 16.490, -26.432, 1.06, 1.83], ["Shaula", 17.560, -37.104, 1.62, -0.22],
	["Sargas", 17.622, -42.998, 1.86, 0.40], ["Dschubba", 16.006, -22.622, 2.29, -0.12],
	["Acrab", 16.091, -19.806, 2.62, -0.07], ["Larawag", 16.836, -34.293, 2.29, 1.15],
	["Girtab", 17.708, -39.030, 2.39, -0.17], ["Lesath", 17.513, -37.296, 2.70, -0.18],
	["Paikauhale", 16.598, -28.216, 2.82, -0.25], ["Alniyat", 16.353, -25.593, 2.89, 0.13],
	["Fang", 15.981, -26.114, 2.89, -0.19], ["Xamidimura", 16.864, -38.048, 3.00, -0.20],
	["Zeta Scorpii", 16.910, -42.362, 3.62, 1.37], ["Eta Scorpii", 17.203, -43.239, 3.33, 0.41],
	["Kaus Australis", 18.403, -34.385, 1.85, -0.03], ["Nunki", 18.921, -26.297, 2.05, -0.13],
	["Ascella", 19.044, -29.880, 2.60, 0.08], ["Kaus Media", 18.350, -29.828, 2.72, 1.38],
	["Kaus Borealis", 18.466, -25.422, 2.81, 1.04], ["Alnasl", 18.097, -30.424, 2.98, 1.00],
	["Phi Sagittarii", 18.761, -26.991, 3.17, -0.11], ["Tau Sagittarii", 19.116, -27.671, 3.32, 1.19],
	["Zubeneschamali", 15.283, -9.383, 2.61, -0.11], ["Zubenelgenubi", 14.848, -16.042, 2.75, 0.15],
	["Brachium", 15.068, -25.282, 3.29, 1.70], ["Zubenelhakrabi", 15.592, -14.789, 3.91, 1.01],
	["Deneb Algedi", 21.784, -16.127, 2.85, 0.29], ["Dabih", 20.350, -14.781, 3.05, 0.79],
	["Algedi", 20.300, -12.508, 3.57, 0.88], ["Nashira", 21.668, -16.662, 3.68, 0.32],
	["Sadalsuud", 21.526, -5.571, 2.87, 0.83], ["Sadalmelik", 22.096, -0.320, 2.95, 0.98],
	["Skat", 22.911, -15.821, 3.27, 0.05],
	["Fomalhaut", 22.961, -29.622, 1.16, 0.09],
	["Diphda", 0.727, -17.987, 2.04, 1.02], ["Menkar", 3.038, 4.090, 2.54, 1.64],
	["Mira", 2.322, -2.978, 3.04, 1.42], ["Baten Kaitos", 1.858, -10.335, 3.73, 1.14],
	["Achernar", 1.629, -57.237, 0.46, -0.16], ["Cursa", 5.131, -5.086, 2.79, 0.13],
	["Zaurak", 3.967, -13.509, 2.95, 1.59], ["Acamar", 2.971, -40.305, 2.88, 0.14],
	# The far south: Crux, Centaurus, Carina, Vela, Puppis, and others
	["Acrux", 12.443, -63.099, 0.77, -0.24], ["Mimosa", 12.795, -59.689, 1.25, -0.23],
	["Gacrux", 12.519, -57.113, 1.59, 1.60], ["Imai", 12.252, -58.749, 2.79, -0.23],
	["Rigil Kentaurus", 14.660, -60.835, -0.27, 0.71], ["Hadar", 14.064, -60.373, 0.61, -0.23],
	["Menkent", 14.111, -36.370, 2.06, 1.01], ["Epsilon Centauri", 13.665, -53.466, 2.30, -0.22],
	["Eta Centauri", 14.592, -42.158, 2.31, -0.19], ["Muhlifain", 12.692, -48.960, 2.17, -0.01],
	["Zeta Centauri", 13.926, -47.288, 2.55, -0.22], ["Delta Centauri", 12.139, -50.722, 2.58, -0.12],
	["Canopus", 6.399, -52.696, -0.74, 0.15], ["Miaplacidus", 9.220, -69.717, 1.67, 0.07],
	["Avior", 8.375, -59.510, 1.86, 1.28], ["Aspidiske", 9.285, -59.275, 2.21, 0.18],
	["Theta Carinae", 10.716, -64.394, 2.76, -0.22],
	["Regor", 8.159, -47.337, 1.83, -0.22], ["Alsephina", 8.745, -54.709, 1.96, 0.04],
	["Suhail", 9.133, -43.433, 2.21, 1.66], ["Markeb", 9.368, -55.011, 2.47, -0.18],
	["Naos", 8.060, -40.003, 2.25, -0.27], ["Pi Puppis", 7.286, -37.097, 2.70, 1.62],
	["Tureis", 8.126, -24.304, 2.81, 0.43],
	["Peacock", 20.427, -56.735, 1.94, -0.20], ["Alnair", 22.137, -46.961, 1.74, -0.13],
	["Tiaki", 22.711, -46.885, 2.07, 1.60], ["Atria", 16.811, -69.028, 1.91, 1.44],
	["Ankaa", 0.438, -42.306, 2.40, 1.09], ["Beta Hydri", 0.429, -77.254, 2.80, 0.62],
	["Alpha Tucanae", 22.308, -60.260, 2.86, 1.39], ["Beta Trianguli Australis", 15.919, -63.430, 2.85, 0.29],
	["Gamma Trianguli Australis", 15.315, -68.679, 2.89, 0.0],
]

## Pairs of stars joined by the faint lines, by name.
const LINES := [
	# Orion
	["Betelgeuse", "Meissa"], ["Meissa", "Bellatrix"], ["Betelgeuse", "Bellatrix"], ["Betelgeuse", "Alnitak"],
	["Bellatrix", "Mintaka"], ["Mintaka", "Alnilam"], ["Alnilam", "Alnitak"], ["Alnitak", "Saiph"],
	["Mintaka", "Rigel"], ["Saiph", "Rigel"],
	# Canis Major, Canis Minor, Lepus
	["Sirius", "Mirzam"], ["Sirius", "Wezen"], ["Wezen", "Adhara"], ["Wezen", "Aludra"], ["Adhara", "Furud"],
	["Procyon", "Gomeisa"], ["Arneb", "Nihal"], ["Arneb", "Phact"],
	# Gemini
	["Castor", "Pollux"], ["Castor", "Mebsuta"], ["Mebsuta", "Tejat"], ["Tejat", "Propus"],
	["Pollux", "Wasat"], ["Wasat", "Alhena"],
	# Taurus
	["Aldebaran", "Prima Hyadum"], ["Prima Hyadum", "Secunda Hyadum"], ["Secunda Hyadum", "Ain"],
	["Ain", "Elnath"], ["Aldebaran", "Tianguan"], ["Prima Hyadum", "Lambda Tauri"],
	# Auriga, Perseus
	["Capella", "Menkalinan"], ["Menkalinan", "Mahasim"], ["Mahasim", "Elnath"], ["Elnath", "Hassaleh"],
	["Hassaleh", "Haedus"], ["Haedus", "Capella"], ["Capella", "Almaaz"],
	["Mirfak", "Gamma Persei"], ["Gamma Persei", "Miram"], ["Mirfak", "Delta Persei"],
	["Delta Persei", "Epsilon Persei"], ["Epsilon Persei", "Zeta Persei"], ["Mirfak", "Algol"],
	# Cassiopeia, Andromeda, Pegasus, Aries, Triangulum
	["Caph", "Schedar"], ["Schedar", "Gamma Cassiopeiae"], ["Gamma Cassiopeiae", "Ruchbah"], ["Ruchbah", "Segin"],
	["Alpheratz", "Delta Andromedae"], ["Delta Andromedae", "Mirach"], ["Mirach", "Almach"],
	["Alpheratz", "Scheat"], ["Scheat", "Markab"], ["Markab", "Algenib"], ["Algenib", "Alpheratz"],
	["Markab", "Homam"], ["Homam", "Biham"], ["Biham", "Enif"], ["Scheat", "Matar"],
	["Hamal", "Sheratan"], ["Sheratan", "Mesarthim"], ["Mothallah", "Beta Trianguli"],
	# Ursa Major, Ursa Minor, Draco, Cepheus
	["Dubhe", "Merak"], ["Merak", "Phecda"], ["Phecda", "Megrez"], ["Megrez", "Dubhe"],
	["Megrez", "Alioth"], ["Alioth", "Mizar"], ["Mizar", "Alkaid"], ["Dubhe", "Muscida"],
	["Polaris", "Yildun"], ["Yildun", "Epsilon Ursae Minoris"], ["Epsilon Ursae Minoris", "Zeta Ursae Minoris"],
	["Zeta Ursae Minoris", "Kochab"], ["Kochab", "Pherkad"], ["Pherkad", "Eta Ursae Minoris"],
	["Eta Ursae Minoris", "Zeta Ursae Minoris"],
	["Eltanin", "Rastaban"], ["Eltanin", "Grumium"], ["Grumium", "Altais"], ["Altais", "Zeta Draconis"],
	["Zeta Draconis", "Eta Draconis"], ["Eta Draconis", "Edasich"], ["Edasich", "Thuban"],
	["Thuban", "Kappa Draconis"], ["Kappa Draconis", "Giausar"],
	["Alderamin", "Alfirk"], ["Alfirk", "Errai"], ["Errai", "Iota Cephei"], ["Iota Cephei", "Zeta Cephei"],
	["Zeta Cephei", "Alderamin"], ["Alfirk", "Iota Cephei"],
	# Bootes, Corona Borealis, Hercules
	["Arcturus", "Muphrid"], ["Arcturus", "Izar"], ["Izar", "Delta Bootis"], ["Delta Bootis", "Nekkar"],
	["Nekkar", "Seginus"], ["Seginus", "Arcturus"],
	["Theta Coronae Borealis", "Nusakan"], ["Nusakan", "Alphecca"], ["Alphecca", "Gamma Coronae Borealis"],
	["Gamma Coronae Borealis", "Delta Coronae Borealis"], ["Delta Coronae Borealis", "Epsilon Coronae Borealis"],
	["Zeta Herculis", "Eta Herculis"], ["Eta Herculis", "Pi Herculis"], ["Pi Herculis", "Epsilon Herculis"],
	["Epsilon Herculis", "Zeta Herculis"], ["Zeta Herculis", "Kornephoros"], ["Epsilon Herculis", "Sarin"],
	["Sarin", "Rasalgethi"],
	# Lyra, Cygnus, Aquila, Delphinus
	["Vega", "Zeta Lyrae"], ["Zeta Lyrae", "Sheliak"], ["Sheliak", "Sulafat"], ["Sulafat", "Delta Lyrae"],
	["Delta Lyrae", "Zeta Lyrae"], ["Vega", "Epsilon Lyrae"],
	["Deneb", "Sadr"], ["Sadr", "Eta Cygni"], ["Eta Cygni", "Albireo"], ["Delta Cygni", "Sadr"],
	["Sadr", "Aljanah"], ["Aljanah", "Zeta Cygni"], ["Delta Cygni", "Iota Cygni"], ["Iota Cygni", "Kappa Cygni"],
	["Tarazed", "Altair"], ["Altair", "Alshain"], ["Altair", "Delta Aquilae"], ["Delta Aquilae", "Lambda Aquilae"],
	["Tarazed", "Okab"], ["Alshain", "Theta Aquilae"],
	["Sualocin", "Rotanev"], ["Rotanev", "Delta Delphini"], ["Delta Delphini", "Gamma Delphini"],
	["Gamma Delphini", "Sualocin"], ["Rotanev", "Aldulfin"],
	# Ophiuchus, Serpens
	["Rasalhague", "Cebalrai"], ["Cebalrai", "Sabik"], ["Sabik", "Zeta Ophiuchi"], ["Zeta Ophiuchi", "Yed Posterior"],
	["Yed Posterior", "Yed Prior"], ["Yed Prior", "Kappa Ophiuchi"], ["Kappa Ophiuchi", "Rasalhague"],
	["Yed Prior", "Unukalhai"],
	# Leo, Cancer, Virgo, Corvus
	["Regulus", "Eta Leonis"], ["Eta Leonis", "Algieba"], ["Algieba", "Adhafera"], ["Adhafera", "Rasalas"],
	["Rasalas", "Ras Elased Australis"], ["Algieba", "Zosma"], ["Zosma", "Denebola"], ["Denebola", "Chertan"],
	["Chertan", "Regulus"], ["Zosma", "Chertan"],
	["Acubens", "Asellus Australis"], ["Asellus Australis", "Asellus Borealis"], ["Asellus Australis", "Tarf"],
	["Spica", "Heze"], ["Heze", "Porrima"], ["Spica", "Porrima"], ["Porrima", "Minelauva"],
	["Minelauva", "Vindemiatrix"], ["Porrima", "Zavijava"],
	["Gienah", "Algorab"], ["Algorab", "Kraz"], ["Kraz", "Minkar"], ["Minkar", "Gienah"],
	# Scorpius, Sagittarius, Libra
	["Acrab", "Dschubba"], ["Dschubba", "Fang"], ["Dschubba", "Alniyat"], ["Alniyat", "Antares"],
	["Antares", "Paikauhale"], ["Paikauhale", "Larawag"], ["Larawag", "Xamidimura"],
	["Xamidimura", "Zeta Scorpii"], ["Zeta Scorpii", "Eta Scorpii"], ["Eta Scorpii", "Sargas"],
	["Sargas", "Girtab"], ["Girtab", "Shaula"], ["Shaula", "Lesath"],
	["Alnasl", "Kaus Media"], ["Kaus Media", "Kaus Australis"], ["Kaus Australis", "Alnasl"],
	["Kaus Media", "Kaus Borealis"], ["Kaus Borealis", "Phi Sagittarii"], ["Phi Sagittarii", "Kaus Media"],
	["Phi Sagittarii", "Nunki"], ["Nunki", "Tau Sagittarii"], ["Tau Sagittarii", "Ascella"],
	["Ascella", "Phi Sagittarii"], ["Ascella", "Kaus Australis"],
	["Zubenelgenubi", "Zubeneschamali"], ["Zubeneschamali", "Zubenelhakrabi"], ["Zubenelhakrabi", "Brachium"],
	["Brachium", "Zubenelgenubi"],
	# Capricornus, Aquarius, Cetus
	["Algedi", "Dabih"], ["Dabih", "Deneb Algedi"], ["Deneb Algedi", "Nashira"], ["Algedi", "Nashira"],
	["Sadalmelik", "Sadalsuud"], ["Sadalsuud", "Skat"],
	["Diphda", "Baten Kaitos"], ["Baten Kaitos", "Mira"], ["Mira", "Menkar"],
	# The far south
	["Acrux", "Gacrux"], ["Mimosa", "Imai"], ["Rigil Kentaurus", "Hadar"], ["Hadar", "Epsilon Centauri"],
	["Epsilon Centauri", "Zeta Centauri"], ["Zeta Centauri", "Eta Centauri"], ["Eta Centauri", "Menkent"],
	["Epsilon Centauri", "Muhlifain"], ["Muhlifain", "Delta Centauri"],
	["Regor", "Alsephina"], ["Alsephina", "Markeb"], ["Markeb", "Suhail"], ["Suhail", "Regor"],
	["Avior", "Aspidiske"], ["Aspidiske", "Theta Carinae"], ["Avior", "Miaplacidus"],
	["Naos", "Pi Puppis"], ["Naos", "Tureis"],
	["Alnair", "Tiaki"], ["Atria", "Beta Trianguli Australis"], ["Beta Trianguli Australis", "Gamma Trianguli Australis"],
	["Gamma Trianguli Australis", "Atria"],
]

const GALACTIC_POLE := Vector2(12.857, 27.13)     # right ascension (hours), declination (degrees)
const GALACTIC_CENTRE := Vector2(17.761, -28.94)

static var _star_map: ImageTexture
static var _line_map: ImageTexture
static var _polar: Array[Vector4] = []           # direction xyz, brightness
static var _polar_colors: Array[float] = []


## Unit vector on the celestial sphere: +z the north celestial pole, +x right ascension 0.
static func direction(ra_hours: float, dec_degrees: float) -> Vector3:
	var ra := ra_hours / 24.0 * TAU
	var dec := deg_to_rad(dec_degrees)
	return Vector3(cos(dec) * cos(ra), cos(dec) * sin(ra), sin(dec))


## 0..1 for the star map: 0 at FAINTEST, 1 at the brightest star (Sirius).
static func brightness(magnitude: float) -> float:
	return clampf((FAINTEST - magnitude) / (FAINTEST + 1.5), 0.0, 1.0)


## 0..1 for the star map from the B-V colour index (-0.4 blue .. 2.0 red).
static func color_index(bv: float) -> float:
	return clampf((bv + 0.4) / 2.4, 0.0, 1.0)


static func star_map() -> ImageTexture:
	if _star_map == null:
		_build()
	return _star_map


static func line_map() -> ImageTexture:
	if _line_map == null:
		_build()
	return _line_map


## The stars near the celestial poles: [direction xyz + brightness, ...] and their colour indices.
static func polar_stars() -> Array[Vector4]:
	if _star_map == null:
		_build()
	return _polar


static func polar_colors() -> PackedFloat32Array:
	if _star_map == null:
		_build()
	return PackedFloat32Array(_polar_colors)


static func _build() -> void:
	var stars: Array = []   # [ra hours, dec degrees, magnitude, bv]
	for s: Array in STARS:
		stars.append([s[1], s[2], s[3], s[4]])
	_add_faint(stars)
	var cells := Image.create_empty(MAP_SIZE.x, MAP_SIZE.y, false, Image.FORMAT_RGBA8)
	var best := PackedFloat32Array()
	best.resize(MAP_SIZE.x * MAP_SIZE.y)
	_polar.clear()
	_polar_colors.clear()
	for s: Array in stars:
		var b := brightness(s[2])
		if b <= 0.0:
			continue
		if absf(s[1]) > POLE_CAP:
			if _polar.size() < 8:
				var d := direction(s[0], s[1])
				_polar.append(Vector4(d.x, d.y, d.z, b))
				_polar_colors.append(color_index(s[3]))
			continue
		var u := fposmod(float(s[0]) / 24.0, 1.0) * MAP_SIZE.x
		var v := (float(s[1]) + 90.0) / 180.0 * MAP_SIZE.y
		var cx := mini(int(u), MAP_SIZE.x - 1)
		var cy := mini(int(v), MAP_SIZE.y - 1)
		var i := cy * MAP_SIZE.x + cx
		if b <= best[i]:
			continue   # one star a cell: the brightest
		best[i] = b
		cells.set_pixel(cx, cy, Color(u - cx, v - cy, b, color_index(s[3])))
	_star_map = ImageTexture.create_from_image(cells)
	_line_map = ImageTexture.create_from_image(_draw_lines())


## Faint stars, the same every time: more of them toward the band of the Milky Way.
static func _add_faint(stars: Array) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7741
	var pole := direction(GALACTIC_POLE.x, GALACTIC_POLE.y)
	var added := 0
	while added < FAINT_STARS:
		var z := rng.randf_range(-1.0, 1.0)
		var a := rng.randf() * TAU
		var d := Vector3(sqrt(1.0 - z * z) * cos(a), sqrt(1.0 - z * z) * sin(a), z)
		var band := exp(-pow(d.dot(pole) / 0.25, 2.0))
		if rng.randf() > 0.3 + 0.7 * band:
			continue
		var dec := rad_to_deg(asin(z))
		if absf(dec) > POLE_CAP:
			continue
		var ra := fposmod(a / TAU * 24.0, 24.0)
		# Many more faint ones than bright ones.
		var magnitude := 6.8 - 2.6 * pow(rng.randf(), 2.2)
		var roll := rng.randf()
		var bv := rng.randf_range(-0.2, 0.4) if roll < 0.45 else (rng.randf_range(0.4, 1.0) if roll < 0.85 else
			(rng.randf_range(1.0, 1.5) if roll < 0.96 else rng.randf_range(1.5, 1.9)))
		stars.append([ra, dec, magnitude, bv])
		added += 1


## The constellation lines: soft white great-circle arcs, in the star map's layout.
static func _draw_lines() -> Image:
	var by_name := {}
	for s: Array in STARS:
		by_name[s[0]] = direction(s[1], s[2])
	var values := PackedByteArray()
	values.resize(LINE_MAP_SIZE.x * LINE_MAP_SIZE.y)
	for pair: Array in LINES:
		if not by_name.has(pair[0]) or not by_name.has(pair[1]):
			push_warning("StarCatalog: no star named %s or %s" % pair)
			continue
		var a: Vector3 = by_name[pair[0]]
		var b: Vector3 = by_name[pair[1]]
		var angle := a.angle_to(b)
		var steps := maxi(2, int(angle / deg_to_rad(0.1)))
		# Leave a little room around each star, so the line doesn't run into it.
		var gap := minf(deg_to_rad(0.5) / maxf(angle, 1e-4), 0.3)
		for k in range(steps + 1):
			_stamp(values, a.slerp(b, lerpf(gap, 1.0 - gap, float(k) / steps)))
	return Image.create_from_data(LINE_MAP_SIZE.x, LINE_MAP_SIZE.y, false, Image.FORMAT_L8, values)


static func _stamp(values: PackedByteArray, d: Vector3) -> void:
	var dec := asin(clampf(d.z, -1.0, 1.0))
	var u := fposmod(atan2(d.y, d.x) / TAU, 1.0) * LINE_MAP_SIZE.x
	var v := (dec / PI + 0.5) * LINE_MAP_SIZE.y
	var stretch := 1.0 / maxf(cos(dec), 0.05)   # a degree across is more cells near the poles
	var reach_x := mini(int(ceil(1.2 * stretch)), 40)
	for dy in range(-1, 2):
		var y := clampi(int(v) + dy, 0, LINE_MAP_SIZE.y - 1)
		for dx in range(-reach_x, reach_x + 1):
			var off := Vector2((int(u) + dx + 0.5 - u) / stretch, int(v) + dy + 0.5 - v)
			var value := int(255.0 * exp(-off.length_squared() / 0.7))
			var i := y * LINE_MAP_SIZE.x + posmod(int(u) + dx, LINE_MAP_SIZE.x)
			if value > values[i]:
				values[i] = value
