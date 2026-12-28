"""Recompute all-data and temporal holdout fits in one MATLAB session. No label input."""
import argparse
import subprocess
from pathlib import Path
from associate_field import run


def launch(inputs, output, matlab='matlab.exe'):
    inputs=inputs.resolve(strict=True)
    output=output.resolve()
    if output == inputs or inputs in output.parents:
        raise ValueError('Keep derived files outside the acquisition inputs')
    output.mkdir(exist_ok=False,parents=True)
    root=Path(__file__).resolve().parents[2]
    if not (root/'functions/isar_fit_joint_cone_tracks.m').is_file():
        raise FileNotFoundError('Run from MD_ZT/experiments/oeo_joint')
    run(inputs,output/'seed',float('inf'))
    run(inputs,output/'split',3.)
    def quote(p):
        return "'"+str(p).replace("'","''")+"'"
    cmd="addpath("+','.join(quote(root/d) for d in ('functions','experiments/oeo_joint','tests'))+");"
    cmd+="test_isar_joint_field;run_joint_field('seed','full');run_joint_field('split','early')"
    subprocess.run([matlab,'-batch',cmd,'-logfile',str(output/'run.log')],cwd=output,check=True)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('accepted',type=Path,help='Result directory from run_oeo_md')
    parser.add_argument('output',type=Path)
    parser.add_argument('--matlab',default='matlab.exe')
    args=parser.parse_args()
    launch(args.accepted,args.output,args.matlab)
