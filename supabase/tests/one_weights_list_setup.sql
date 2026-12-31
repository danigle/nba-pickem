-- Settings as 015 allowed them, saved before 016 runs (see one_weights_list_test.sql).
update leagues set top_mode = 'favor', team_weights = '{"LAL": "top3", "OKC": 5, "SAC": 1.5}' where id = 1;
update leagues set top_mode = 'off', team_weights = '{"BOS": 0.75, "SAC": 0}' where id = 2;
