# num-kmeans

K-means clustering of screens described by eight numbers each: Lloyd's algorithm over flat arrays of doubles, point after point.

- Setup, from `Rng(1)`: 24 centres of 8 coordinates `float() * 10`. Then 60,000 points; each draws its centre (`below(24)`) and, per coordinate, adds `(float() + float() + float() - 1.5) * 2` to that of the centre.
- One iteration looks for 16 clusters. They start at 16 different points, `Rng(i).below(60_000)` each, drawn again if the point is taken. At first every point belongs to cluster 0. Then come 10 steps.
- A step puts each point into the cluster with the least squared distance to its centroid, the lower number if equal. Then every centroid becomes the mean of its points: the sum per coordinate, in the order of the points, divided by their number. A cluster without points stays where it is.
- Hash: after each step the sum of all squared distances, in the order of the points, and how many points changed their cluster. At the end the centroids, the number of points in each cluster and the cluster of every point.
