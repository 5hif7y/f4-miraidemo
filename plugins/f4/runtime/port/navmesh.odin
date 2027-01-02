package f4_port

import "base:runtime"
import "core:math"
import "core:math/linalg"

// Computes the 3D centroid of triangle `ti` inside a decoded NAVM mesh (FO4 coordinates).
navmesh_tri_centroid :: proc(nm: ^NavMesh_Data, ti: i32) -> [3]f32 {
	if nm == nil || ti < 0 || int(ti) >= len(nm.triangles) {return {}}
	t := nm.triangles[ti]
	nv := len(nm.vertices)
	if int(t.v[0]) >= nv || int(t.v[1]) >= nv || int(t.v[2]) >= nv {return {}}
	return (nm.vertices[t.v[0]] + nm.vertices[t.v[1]] + nm.vertices[t.v[2]]) * (1.0 / 3.0)
}

// Finds the closest NavMesh triangle to `pos_fo4` (XY-weighted so vertical offset does not reject valid floor).
navmesh_nearest_tri :: proc(nm: ^NavMesh_Data, pos_fo4: [3]f32) -> (tri_idx: i32, dist2: f32) {
	if nm == nil || len(nm.triangles) == 0 {return -1, math.F32_MAX}
	best: i32 = -1
	best_d2 := f32(math.F32_MAX)
	for i in 0 ..< len(nm.triangles) {
		c := navmesh_tri_centroid(nm, i32(i))
		dx := c.x - pos_fo4.x
		dy := c.y - pos_fo4.y
		dz := (c.z - pos_fo4.z) * 0.5
		d2 := dx*dx + dy*dy + dz*dz
		if d2 < best_d2 {
			best_d2 = d2
			best = i32(i)
		}
	}
	return best, best_d2
}

// A* pathfinding over Fallout 4 NAVM triangle adjacency (`NavMesh_Tri.edges`).
// Returns a slice of waypoints in FO4 coordinates from start to goal.
navmesh_find_path :: proc(
	nm: ^NavMesh_Data,
	start_fo4, goal_fo4: [3]f32,
	max_nodes := 256,
	allocator := context.temp_allocator,
) -> (waypoints: [][3]f32, ok: bool) {
	if nm == nil || len(nm.triangles) == 0 {return nil, false}
	start_tri, sd2 := navmesh_nearest_tri(nm, start_fo4)
	goal_tri, gd2 := navmesh_nearest_tri(nm, goal_fo4)
	if start_tri < 0 || goal_tri < 0 || sd2 > 2500.0 * 2500.0 || gd2 > 2500.0 * 2500.0 {
		return nil, false
	}
	if start_tri == goal_tri {
		out := make([][3]f32, 1, allocator)
		out[0] = goal_fo4
		return out, true
	}

	nt := len(nm.triangles)
	goal_c := navmesh_tri_centroid(nm, goal_tri)

	g_score := make(map[i32]f32, 64, context.temp_allocator)
	f_score := make(map[i32]f32, 64, context.temp_allocator)
	came_from := make(map[i32]i32, 64, context.temp_allocator)
	closed := make(map[i32]bool, 64, context.temp_allocator)
	open := make([dynamic]i32, 0, 64, context.temp_allocator)

	g_score[start_tri] = 0
	f_score[start_tri] = linalg.distance(navmesh_tri_centroid(nm, start_tri), goal_c)
	append(&open, start_tri)

	best_tri := start_tri
	best_h := f_score[start_tri]
	expanded := 0

	for len(open) > 0 && expanded < max_nodes {
		// Pop lowest f_score from open list
		best_oi := 0
		best_f := f_score[open[0]]
		for oi in 1 ..< len(open) {
			f := f_score[open[oi]]
			if f < best_f {
				best_f = f
				best_oi = oi
			}
		}
		cur := open[best_oi]
		unordered_remove(&open, best_oi)
		if closed[cur] {continue}
		closed[cur] = true
		expanded += 1

		cur_c := navmesh_tri_centroid(nm, cur)
		cur_h := linalg.distance(cur_c, goal_c)
		if cur_h < best_h {
			best_h = cur_h
			best_tri = cur
		}
		if cur == goal_tri {
			best_tri = cur
			break
		}

		tri := nm.triangles[cur]
		cur_g := g_score[cur]
		for edge in tri.edges {
			nbr := i32(edge)
			if nbr < 0 || int(nbr) >= nt || closed[nbr] {continue}
			nbr_c := navmesh_tri_centroid(nm, nbr)
			tent_g := cur_g + linalg.distance(cur_c, nbr_c)
			old_g, has_g := g_score[nbr]
			if !has_g || tent_g < old_g {
				came_from[nbr] = cur
				g_score[nbr] = tent_g
				f_score[nbr] = tent_g + linalg.distance(nbr_c, goal_c)
				append(&open, nbr)
			}
		}
	}

	// Reconstruct path from best_tri back to start_tri
	rev := make([dynamic][3]f32, 0, 32, context.temp_allocator)
	append(&rev, best_tri == goal_tri ? goal_fo4 : navmesh_tri_centroid(nm, best_tri))
	cur := best_tri
	guard := 0
	for cur != start_tri && guard < max_nodes {
		prev, has_prev := came_from[cur]
		if !has_prev {break}
		append(&rev, navmesh_tri_centroid(nm, prev))
		cur = prev
		guard += 1
	}

	// Reverse and thin out very close consecutive waypoints
	out := make([dynamic][3]f32, 0, len(rev), allocator)
	for i := len(rev) - 1; i >= 0; i -= 1 {
		pt := rev[i]
		if len(out) > 0 && i > 0 && linalg.distance(out[len(out)-1], pt) < 28.0 {
			continue
		}
		append(&out, pt)
	}
	return out[:], len(out) > 0
}
